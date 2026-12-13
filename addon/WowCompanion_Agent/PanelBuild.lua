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

-- a place in words: its zone's name, never raw coordinates (ui-style 13: a place is words or a map door;
-- R16 brd-3, a map's marks read "5.8, 47.6"); nil where the game names no zone for it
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
	return z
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

-- A canonical Companion address as a Style.List row: the row its own tab draws (WC.Pages.Row: an errand
-- is the Errands tab's row, its name and state its own, never the agent's label), else a door enriched
-- with live game/Compendium/Market data.
local function addressDoor(addr, label, detail, keyPrefix)
	local own = WC.Pages.Row(addr, keyPrefix or "link:")
	if own then return own end
	local parsed = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(addr)
	local name, right, icon, atlas, spot, rightSample = label, nil, nil, false, nil, nil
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
				local bags = held and held.bags
				right = m and m.floor and S.Money(m.floor) or (bags and bags > 0 and S.Count(bags) or "")
			elseif (parsed.sub == "npc" or parsed.sub == "object") and num then
				local info = comp and comp.thing and comp.thing(parsed.sub, num)
				name = name or (info and info.name) or (parsed.sub .. " " .. num)
				atlas, icon = true, (info and info.atlas) or (parsed.sub == "object" and "vignetteloot" or "vignettekill")
				spot = info and info.spots and info.spots[1]
				local yd = spot and WC.YardsTo(spot.map, spot.x, spot.y)
				right = yd and S.Yards(yd) or ""
				rightSample = S.YARD_SAMPLE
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
		right = right, rightSample = rightSample,
		icon = icon,
		atlas = atlas,
		dest = WC.Row.To(addr),
		spot = spot,
	}
	row.secondary = WC.Aim.Guide("Panel", spot)
	return row
end

local function marketKey(itemID, houseArg, mk)
	local house = (mk and mk.house and mk.house(houseArg)) or houseArg or ""
	local id = tonumber(itemID)
	return id and (id .. ":" .. house) or nil, house
end

local function marketOf(sec, mk)
	if sec.kind == "chart" then return marketKey(sec.item, sec.house, mk) end
	local p = sec.to and WC.Pages.Parse(sec.to)
	if p and p.domain == "chart" then return marketKey(p.arg, p.sub, mk) end
end

-- Each item/house contributes its market block once. The first chart occupies the panel's chart slot.
local function addBlock(out, chart, lines, key, owned)
	if key and owned then
		if owned.marketItems[key] == "shown" then return end
		owned.marketItems[key] = "shown"
	end
	out.chart = out.chart or chart
	for _, ln in ipairs(lines or {}) do out.lines[#out.lines + 1] = ln end
end

local function mergePage(out, page, isPrimary, key, owned)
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
	if page.placeSpot and not out.placeSpot then out.placeSpot = page.placeSpot end
	if page.hasLive then out.hasLive = true end
	if page.waiting then out.waiting = true end
	addBlock(out, page.chart, page.lines, key, owned)
	for _, tbl in ipairs(page.tableLines or {}) do
		out.tableLines = out.tableLines or {}
		out.tableLines[#out.tableLines + 1] = tbl
	end
	for _, it in ipairs(page.items or {}) do out.items[#out.items + 1] = it end
end

local function addPage(out, sec, isPrimary, viewKey, owned)
	local addr = sec.to
	if not addr or addr == "" then return end
	local page = WC.Pages and WC.Pages.Resolve and WC.Pages.Resolve(addr, { viewKey = isPrimary and viewKey or nil, part = sec.part, owner = sec })
	if page then
		mergePage(out, page, isPrimary, marketOf(sec, cap("market")), owned)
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
		local yd = spot and WC.YardsTo(mapID, spot.x, spot.y)
		-- where it is the map shows, and its distance the row's right: the line under its name the
		-- answer's own words, never its coordinates
		local detail = spot and mark.note
			or (not spot and (subject and subject.loading and subject.loading.words or "No recorded position on this map")) or nil
		out.items[#out.items + 1] = {
			kind = mark.to and "door" or "thing", key = key, dest = WC.Row.To(mark.to),
			label = i == 1 and (sec.label or (sec.route and "ROUTE" or "MARKS")) or nil,
			name = sec.route and ("%d. %s"):format(i, name) or name, detail = detail,
			right = yd and S.Yards(yd) or "", rightSample = S.YARD_SAMPLE, icon = atlas, atlas = true,
			spot = spot, mapMarkKey = key, secondary = WC.Aim.Guide("Panel", spot),
		}
		out.placeSpot = out.placeSpot or spot
	end
	out.map, out.stages, out.hasLive = view, nil, true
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
	local chart = { reads = reads, line = refLine, span = span, words = "none" }
	if not out.title then out.title = WC.ItemName(itemID) or ("Item " .. itemID) end
	out.address = out.address or (sec.house and ("chart:" .. itemID .. ":" .. sec.house) or ("chart:" .. itemID))
	addBlock(out, chart, mk and mk.lines and mk.lines(itemID, sec.house), marketOf(sec, mk), owned)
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

local function slotStatus(slot, state)
	local info = C_PaperDollInfo and C_PaperDollInfo.GetInventorySlotInfoForInvSlot
	local ok, _, texture, _, slotName = false, nil, nil, nil, nil
	if info then ok, _, texture, _, slotName = pcall(info, slot) end
	local name = ok and type(shown(slotName)) == "string" and shown(_G[slotName]) or nil
	local lines = { { left = type(name) == "string" and name or ("Slot " .. slot) } }
	lines.icon, lines.kind = ok and shown(texture) or nil, state == "empty" and EMPTY or "Unavailable"
	return { tip = lines, state = state }
end

-- Only a readable vacant slot has a zero baseline.
local function gearPiece(raw)
	local p = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(raw)
	if not p then return nil end
	local link
	if p.domain == "equip" then
		local ok, value = pcall(GetInventoryItemLink, "player", p.arg)
		if not ok or secret(value) then return slotStatus(p.arg, "hidden") end
		if value == nil then
			local read, id = pcall(GetInventoryItemID, "player", p.arg)
			return slotStatus(p.arg, read and not secret(id) and id == nil and "empty" or "hidden")
		end
		if type(value) ~= "string" or value == "" then return slotStatus(p.arg, "hidden") end
		link = value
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
	if new.state or worn.state or type(new.score) == "string" or type(worn.score) == "string" then return {} end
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

-- A missing key contributes zero. A restricted stat invalidates the whole comparison.
local function scoreOf(piece, weights)
	if piece.state == "empty" then return 0 end
	if piece.state then return piece.tip.kind end
	local ok, stats = pcall(C_Item.GetItemStats, piece.link)
	stats = ok and shown(stats)
	if type(stats) ~= "table" then return "Unavailable" end
	local sum = 0
	for _, w in ipairs(weights.stats) do
		local v = stats[w.stat]
		if secret(v) or (v ~= nil and type(v) ~= "number") then return "Unavailable" end
		if v then sum = sum + v * w.weight end
	end
	return sum
end
local WEIGHTS_FROM = { profile = "your profile", reasoning = "the agent's reasoning" }
local function scoreSummary(a, b)
	if type(a) ~= "number" or type(b) ~= "number" then
		return { text = "Weighted score", value = type(a) == "string" and a or type(b) == "string" and b or S.UNKNOWN, kind = "dim" }
	end
	return { summary = { { "Weighted change", ("%+.1f"):format(b - a), role = "lead",
		tone = b > a and "good" or b < a and "bad" or nil, sub = ("%.1f to %.1f"):format(a, b) } } }
end

local function addWeights(out, weights, rows)
	for _, r in ipairs(rows) do
		if not r[2] then
			local a = r[1].score
			out.lines[#out.lines + 1] = { text = r[1].tip[1].left, value = type(a) == "number" and ("%.1f"):format(a) or a }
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

local function toneKind(tone)
	return tone == "good" and "good" or tone == "bad" and "bad" or tone == "gold" and "title" or tone == "dim" and "dim" or nil
end

local COMPARE_COL = {
	price = "AH", vendor = "Vendor", bags = "Bags", level = "Lvl", ilvl = "iLvl",
	kills = "Kills", windows = "Looted", place = "Place", distance = "Away",
}
-- each metric's value in words, for a row's line under its name where its run is no grid (Style.List's
-- facts): the value with what it counts; one not known, its column's title and the unknown mark
local COMPARE_WORDS = {
	price = function(v) return "AH " .. v end, vendor = function(v) return "Vendor " .. v end,
	bags = function(v) return v .. " in bags" end, level = function(v) return "Level " .. v end,
	ilvl = function(v) return "Item level " .. v end, kills = function(v) return v .. " kills" end,
	windows = function(v) return v .. " looted" end, place = function(v) return v end,
	distance = function(v) return v .. " away" end,
}
local function compareData(rawAddr, idx, comp, mk)
	local door = addressDoor(rawAddr, nil, nil, "cmp:" .. idx .. ":")
	local addr = WC.Row.Address(door) or rawAddr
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
			metrics.kills = info.kills and S.Count(info.kills)
			metrics.windows = info.corpses and S.Count(info.corpses)
			-- its place said as its pages say it (the summary's where), with its distance
			metrics.place = info.where
			metrics.distance = info.away and S.Yards(math.floor(info.away + 0.5)) or nil
		end
	elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "encounter" and tonumber(p.arg) then
		local info = comp and comp.thing and comp.thing("encounter", tonumber(p.arg))
		if info then
			metrics.kills = info.kills and S.Count(info.kills)
			metrics.place = info.where
		end
	end
	return { door = door, name = door.name, icon = door.icon, atlas = door.atlas, metrics = metrics }
end

local function addCompare(out, sec)
	local targets = sec.items
	local mk = cap("market")
	local comp = cap("compendium")
	local items = {}
	for idx, rawAddr in ipairs(targets) do items[idx] = compareData(rawAddr, idx, comp, mk) end
	local firstParsed = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(targets[1])
	local isNpc = firstParsed and (firstParsed.sub == "npc" or firstParsed.sub == "encounter")
	-- the columns asked for, each kept (a cell nothing fills shows the unknown mark: Style.List); none
	-- asked, the kind's own, those no thing fills left out
	local metrics = sec.metrics
	if not metrics or #metrics == 0 then
		metrics = {}
		for _, met in ipairs(isNpc and { "level", "kills", "windows", "place" } or { "price", "vendor", "bags" }) do
			for _, it in ipairs(items) do
				if it.metrics[met] ~= nil then
					metrics[#metrics + 1] = met
					break
				end
			end
		end
	end
	-- each thing is its row, a door carrying its columns (Style.List's cells under the label's titles):
	-- one cursor, cross goes in; never a table above a list repeating it (the player, 2026-12-11)
	local titles = {}
	-- a column of words (place) reads from its left, numbers from their right (Style.List's columns)
	for j, met in ipairs(metrics) do
		local title = COMPARE_COL[met] or met
		if met == "place" then title = { text = title, left = true }
		elseif met == "distance" then title = { text = title, sample = S.YARD_SAMPLE } end
		titles[j] = title
	end
	local text = (sec.label or "COMPARE"):upper()
	for i, it in ipairs(items) do
		local row = it.door
		row.label = i == 1 and (#metrics > 0 and { text = text, cols = titles } or text) or nil
		if #metrics > 0 then
			row.cells = {}
			local words = {}
			row.parts = {}
			for j, met in ipairs(metrics) do
				local v = it.metrics[met]
				row.cells[j] = v
				words[j] = v and (COMPARE_WORDS[met] and COMPARE_WORDS[met](v) or v) or ((COMPARE_COL[met] or met) .. " " .. S.UNKNOWN)
				-- its parts in order: each value's words and meaning (a value not known means nothing
				-- another mention could repeat)
				row.parts[j] = { key = v and met or nil, words = words[j] }
			end
			row.facts = table.concat(words, ", ")
			-- its columns say what it is and where: the door's own value and detail would say it twice
			row.right, row.rightSample, row.detail = nil, nil, nil
		end
		out.items[#out.items + 1] = row
	end
	out.hasLive = true
end

local function addList(out, sec)
	local first = true
	for idx, e in ipairs(sec.entries or {}) do
		local row
		if e.to then
			row = addressDoor(e.to, e.label, e.note or e.detail, "list:" .. idx .. ":")
		elseif e.macro then
			row = {
				kind = "command",
				key = "list:" .. idx .. ":" .. (e.label or e.macro),
				name = e.label or "Run",
				detail = e.note,
				action = { words = e.label or "Run", macro = e.macro, hold = e.cost and WC.HOLD or nil, cost = e.cost == true },
			}
		elseif type(e.page) == "table" then
			local subTitle = e.page.title or e.label or ("Option " .. idx)
			row = {
				kind = "door",
				key = "list:page:" .. idx .. ":" .. subTitle,
				name = e.label or subTitle,
				detail = e.note or e.detail,
				dest = WC.Row.Place { id = "sub:" .. idx .. ":" .. subTitle, title = subTitle, spec = e.page },
			}
		elseif e.map and e.x and e.y then
			local spot = { map = e.map, x = e.x, y = e.y, name = e.label or spotLabel(e) or "A spot on the map" }
			local yd = WC.YardsTo(e.map, e.x, e.y)
			row = {
				kind = "thing",
				key = ("list:%d:spot:%d:%.1f:%.1f"):format(idx, e.map, e.x, e.y),
				name = e.label or spot.name,
				detail = e.note or spotLabel(spot),
				right = yd and S.Yards(yd) or "", rightSample = S.YARD_SAMPLE,
				icon = "Waypoint-MapPin-Untracked", atlas = true,
				spot = spot,
				secondary = WC.Aim.Guide("Panel", spot),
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
	local stages, current, selected, nextSpot = {}
	for i, st in ipairs(steps) do
		local done, statusWords, tone, countText, mark = false, nil, "normal", nil, nil
		local name = st.label
		local targetAddr = st.to
		local p = targetAddr and WC.Pages and WC.Pages.Parse and WC.Pages.Parse(targetAddr)
		local spot = st.map and st.x and st.y and shallow(st) or nil
		if spot then spot.name = name end
		-- a step its address's own tab draws as a row (an errand: the Errands tab's) is that row
		local macro = not targetAddr and st.macro
		local own = targetAddr and WC.Pages.Row(targetAddr, "planstep:")
		if own then
			name, done, spot = own.name, own.e and own.e.doneAt ~= nil, own.spot or spot
		elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "quest" and tonumber(p.arg) then
			local qid = tonumber(p.arg)
			local lv = WC.LiveValue.Read({ kind = "quest", id = qid, label = name })
			name, done, statusWords, tone, mark = lv.label, lv.done == true, lv.value, lv.tone or "normal", lv.mark
			if not spot and comp and comp.thing then
				local quest = comp.thing("quest", qid)
				local role = lv.state == "complete" and "Ends" or lv.status == "completed-empty" and "Starts"
				for _, point in ipairs(quest and quest.spots or {}) do
					if role and point.role == role then
						if spot then spot = nil break end
						spot = point
					end
				end
			end
		elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "item" and tonumber(p.arg) then
			local lv = WC.LiveValue.Read({ kind = "bag_count", id = tonumber(p.arg), need = st.need or 1, label = name })
			name, done = lv.label, lv.done == true
			if lv.status == "unavailable" then statusWords, tone = "Inventory unavailable", "dim"
			else countText, statusWords, tone = lv.value, done and "Done" or "Collect", done and "normal" or "gold" end
		elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "recipe" and tonumber(p.arg) then
			local sid = tonumber(p.arg)
			name = name or (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(sid)) or ("Spell " .. sid)
			done = (IsSpellKnown and IsSpellKnown(sid)) or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(sid)) or false
			statusWords = done and "Done" or "Learn"
		elseif p and p.domain == "compendium" and p.kind == "thing" and (p.sub == "npc" or p.sub == "object") and tonumber(p.arg) then
			local view = comp and comp.map and comp.map(p.sub, tonumber(p.arg), st.map, st.service)
			name = name or (view and view.name) or targetAddr
			spot = spot or view and view.place
		end

		name = name or ("Step " .. i)
		local yd = spot and WC.YardsTo(spot.map, spot.x, spot.y)
		if spot and spot.map then
			if not current or current.map ~= spot.map then
				current = { map = spot.map, stops = {} }
				stages[#stages + 1] = current
			end
			local chosen = not done and not selected
			if chosen then selected, nextSpot = current, spot end
			local stop = shallow(spot)
			stop.n, stop.done, stop.chosen = i, done, chosen
			stop.key, stop.label = "planstep:" .. i, name
			current.stops[#current.stops + 1] = stop
		else
			current = nil
		end
		local row = own or {
			kind = macro and "command" or (targetAddr and "door" or "thing"),
			key = "planstep:" .. i,
			name = name, detail = st.note,
			-- a quest's step its quest's mark, as the Compendium draws it; another step the errands' ring
			icon = mark or (done and "common-icon-checkmark" or "talents-node-circle-gray"), atlas = true, iconSize = 14,
			tint = not mark and (done and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 }) or nil,
			state = { words = statusWords or (done and "Done" or st.note or ""), tone = tone, count = countText, away = yd and S.Yards(math.floor(yd + 0.5)) or "" },
			dest = WC.Row.To(targetAddr),
			spot = spot, mapMarkKey = spot and ("planstep:" .. i) or nil,
		}
		if own then
			row.key, row.mapMarkKey = "planstep:" .. i, spot and ("planstep:" .. i) or nil
		else
			if macro then
				row.action = { words = name, macro = macro, hold = st.cost and WC.HOLD or nil, cost = st.cost == true }
			end
			row.secondary = WC.Aim.Guide("Panel", spot)
		end
		if i == 1 then row.label = (sec.label or "PLAN"):upper() end
		out.items[#out.items + 1] = row
	end
	if #stages > 0 and not out.map then
		out.stages, out.map, out.placeSpot = stages, selected or stages[1], nextSpot
		if #stages > 1 then out.lines[#out.lines + 1] = { text = "Route stages", value = S.Count(#stages) } end
	end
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
	local hasPlayer
	for _, who in ipairs(people) do if who.me then hasPlayer = true end end
	if not hasPlayer then
		local h = WC.LiveValue.Holdings(sec.item)
		place(nil, "Equipped", h.equipped.count)
		place(nil, "Bags", h.bags.count)
		if not h.bags.complete then place(nil, "Carried", h.carried.count) end
		place(nil, h.bank.source == "cache" and "Bank (cached)" or "Bank", h.bank.count, h.bank.source == "snapshot" and h.bank.at or nil)
	end
	for _, who in ipairs(people) do
		if who.me then
			place(who.name, "equipped", who.worn)
			if not who.bags then place(who.name, "carried", who.carried) end
		end
		place(who.name, "bags", who.bags, who.bagsAt)
		place(who.name, "bank", who.bank, who.bankAt)
		place(who.name, "mail", who.mail, who.mailAt)
	end
	local icon = itemIcon(sec.item)
	local itemName = WC.ItemName(sec.item)
	if sec.label then
		out.lines[#out.lines + 1] = { kind = "head", text = sec.label:upper() }
	elseif #entries > 0 and itemName then
		out.lines[#out.lines + 1] = { kind = "head", text = itemName:upper() }
	end
	if #entries == 0 then
		out.lines[#out.lines + 1] = { text = itemName or "Holdings", value = #unread > 0 and "Inventory incomplete" or "None held", icon = icon }
	else
		for i, e in ipairs(entries) do
			out.lines[#out.lines + 1] = { text = e.label, value = e.count, icon = i == 1 and icon or nil }
			if e.at then
				out.lines[#out.lines + 1] = { text = e.label .. " " .. e.verb, value = S.Ago(e.at), kind = "dim" }
			end
		end
	end
	if #unread > 0 then
		out.lines[#out.lines + 1] = { text = "Unavailable", value = table.concat(unread, ", "), kind = "dim" }
	end
	out.hasLive = true
end

-- Market sections (`chart` section or `chart:` page) own price and scan age for their item/house;
-- live `price` readings own them when no market section covers that item/house.
local function collectMarketOwned(sections, viewPage)
	local mk = cap("market")
	local owned = {
		marketItems = {},
		marketHouses = {},
		livePrices = {},
		liveHouses = {},
		seenScanAge = {},
	}
	local function reserve(sec)
		local key, house = marketOf(sec, mk)
		if key then
			owned.marketItems[key] = "reserved"
			owned.marketHouses[house] = true
		end
	end
	if viewPage then reserve(viewPage) end
	for _, sec in ipairs(sections) do
		if sec.kind == "chart" or sec.kind == "page" then
			reserve(sec)
		elseif sec.kind == "live" then
			for _, v in ipairs(sec.values or {}) do
				if v.kind == "price" then
					local key, house = marketKey(v.id, v.house, mk)
					if key then owned.liveHouses[house] = true end
				end
			end
		end
	end
	return owned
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
		local skip, house
		if v.kind == "price" then
			local key
			key, house = marketKey(v.id, v.house, mk)
			skip = key and (owned.marketItems[key] or owned.livePrices[key])
			if key then owned.livePrices[key] = true end
		elseif v.kind == "scan_age" then
			local _, h = marketKey(nil, v.house, mk)
			skip = owned.marketHouses[h] or owned.liveHouses[h] or owned.seenScanAge[h]
			owned.seenScanAge[h] = true
		end
		if not skip then
			local r = WC.LiveValue.Read(v)
			if r.rows then
				for _, row in ipairs(r.rows) do
					if row.kind ~= "scan_age" or not (owned.marketHouses[house] or owned.seenScanAge[house]) then
						addRow(row.label, row.value, row.icon, row.progress, row.tone)
						if row.kind == "scan_age" then owned.seenScanAge[house] = true end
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
		local label = b.label
		local row = WC.Row.Command { key = "act:" .. i .. ":" .. label, name = label, detail = b.detail }
		if b.macro then
			row.action = { words = label, macro = b.macro, hold = b.cost and WC.HOLD or nil, cost = b.cost == true }
		elseif b.guide or b.pin then
			local spot = resolvePlace(b.guide or b.pin)
			row.spot = spot
			row.detail = b.detail or (spot and spotLabel(spot))
			if b.guide then row.action = WC.Aim.Guide("Panel", spot, label)
			else row.action = PB.Pin(spot, label) end
			if not row.action then row.action = { cant = spot and "Unavailable" or "Unknown" } end
		elseif b.open_tab then
			row.action = { words = label, fn = function() openInTab(b.to) end }
			if not (openInTab and WC.Pages.CanOpenTab(b.to)) then row.action.cant = "Unavailable" end
		else
			row.kind, row.dest = "door", WC.Row.To(b.to)
			if not WC.Pages.CanResolve(b.to) then row.action = { cant = "Unavailable" } end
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
local function addFacts(out, sec)
	-- no heading the answer did not give (a made-up "FACTS" names nothing)
	local heading = sec.label and sec.label:upper() or nil
	local said, doors = false, #out.items
	local subjects, labels, cells, things, titles = {}, {}, {}, {}, {}
	for i, r in ipairs(sec.rows or {}) do
		if r.kind == "thing" then
			local row = addressDoor(r.to, nil, nil, "fact:" .. i .. ":")
			if #out.items == doors then row.label = heading end
			out.items[#out.items + 1] = row
			things[r.to] = row
		elseif r.of then
			if not cells[r.of] then
				cells[r.of] = {}
				subjects[#subjects + 1] = r.of
			end
			-- a value's meaning: its metric (a compare's), else its label; its column titled as a
			-- compare's for a metric
			local key = r.metric and COMPARE_COL[r.metric] and r.metric or ("label:" .. r.label)
			if not labels[key] then
				labels[key] = #labels + 1
				labels[#labels + 1] = key
				titles[#titles + 1] = r.metric and COMPARE_COL[r.metric] or r.label
			end
			local v, tone = FACT[r.kind](r)
			cells[r.of][key] = { v, tone, none = r.kind == "none", label = r.label }
		else
			if not said and heading then out.lines[#out.lines + 1] = { kind = "head", text = heading } end
			said = true
			local value, kind = FACT[r.kind](r)
			out.lines[#out.lines + 1] = { text = r.label, value = value, kind = kind }
		end
	end
	if #subjects == 0 then return end
	-- values of things: each thing its row, a door carrying its values as a compare's do (Style.List's
	-- cells under the label's titles while the names fit, else in words under its name), so each thing
	-- is listed once in the panel and its values join its row wherever it first stands
	for k, addr in ipairs(subjects) do
		-- a thing this section lists as a thing carries its values on that row: one row a thing
		local own = things[addr]
		local row = own or addressDoor(addr, nil, nil, "factof:" .. k .. ":")
		row.cells, row.right, row.rightSample, row.detail, row.parts = {}, nil, nil, nil, {}
		local words, nothing = {}, {}
		for j, key in ipairs(labels) do
			local c = cells[addr][key]
			row.cells[j] = c and c[1] or nil
			if c and c.none then
				-- what nothing is known of, said once on the row: "None known: recorded kills, drops"
				nothing[#nothing + 1] = c.label:sub(1, 1):lower() .. c.label:sub(2)
				row.parts[#row.parts + 1] = { key = key }
			else
				local met = key:match("^label:") == nil and key or nil
				words[#words + 1] = met and c and COMPARE_WORDS[met](c[1]) or (titles[j] .. " " .. (c and c[1] or S.UNKNOWN))
				row.parts[#row.parts + 1] = { key = c and key or nil, words = words[#words] }
			end
		end
		if #nothing > 0 then
			words[#words + 1] = "None known: " .. table.concat(nothing, ", ")
			row.parts[#row.parts + 1] = { words = words[#words] }
		end
		row.facts = table.concat(words, ", ")
		if k == 1 then row.label = { text = heading or "", cols = titles } end
		if not own then out.items[#out.items + 1] = row end
	end
end

-- The reload the player is asked for, a protected press (ReloadUI): an actions button as an agent
-- would write it, at the top of the panel's root while opts.reload
local RELOAD = { buttons = { { label = "Reload UI", macro = "/reload" } } }

-- What a section added, in the answer's order (out.flow, Panel's layContent): its lines, its tables,
-- then its rows, each a part { lines = list } or { items = first, last } of out's
local function flowOf(out, fn, answer)
	local l0, t0, i0 = #out.lines, #(out.tableLines or {}), #out.items
	fn()
	-- each thing once among the answer's own sections (the player, 2026-12-11): a door to a thing an
	-- earlier one already opens leaves, its words going under that row's name; its section's label
	-- passes to the next row. Within one section a thing may stand twice (a page's DROPS and SKINNED,
	-- 2026-12-10), and an embedded page is the Compendium's own (answer false). Rows are kept by index:
	-- each section's rows are copied after it is built.
	out.at = out.at or {}
	local mine, k = {}, i0 + 1
	while answer and k <= #out.items do
		local it = out.items[k]
		local addr = WC.Row.Address(it)
		local first = addr and out.items[out.at[addr] or 0]
		if first then
			-- what the later mention says that the row does not already: each meaning once on a row (a
			-- metric or a label, never "2 kills" and "Kills logged 2"), in the later row's own order
			first.has = first.has or {}
			for _, p in ipairs(first.parts or {}) do if p.key then first.has[p.key] = true end end
			local said = {}
			for _, p in ipairs(it.parts or {}) do
				if not (p.key and first.has[p.key]) then said[#said + 1] = p.words end
				if p.key then first.has[p.key] = true end
			end
			local note = #said > 0 and table.concat(said, ", ") or nil
			if it.detail and it.detail ~= "" then note = note and (note .. "\n" .. it.detail) or it.detail end
			if note and note ~= first.detail then first.detail = first.detail and (first.detail .. "\n" .. note) or note end
			if it.label and out.items[k + 1] and not out.items[k + 1].label then out.items[k + 1].label = it.label end
			table.remove(out.items, k)
		else
			if addr then mine[addr] = mine[addr] or k end
			k = k + 1
		end
	end
	for to, it in pairs(mine) do out.at[to] = it end
	-- a section's label once, where it first stands; none on a section that is one thing alone; never a
	-- label an earlier section has (the player, 2026-12-11: "THE ITEM" twice, and useless even once).
	-- The answer's own sections: an embedded page keeps its own labels (with its BOSSES taken away, a
	-- page's list of an instance's other bosses stood unnamed under the answer's, R14 hoj)
	local function text(l) return type(l) == "table" and l.text or l end
	local heads, said = {}, nil
	for n = l0 + 1, #out.lines do
		if out.lines[n].kind == "head" then heads[#heads + 1] = n end
	end
	local alone = #out.items - i0 == 1 and #(out.tableLines or {}) == t0 and #out.lines - l0 == #heads
	out.labels = out.labels or {}
	if not answer then heads = {} end
	for n = #heads, 1, -1 do
		local t = out.lines[heads[n]].text
		if alone or out.labels[t] then table.remove(out.lines, heads[n]) else said = said or t end
	end
	for n = i0 + 1, answer and #out.items or i0 do
		local it = out.items[n]
		local t = text(it.label)
		if t and t ~= "" and (alone or out.labels[t] or (said and t == said)) then
			-- the words go; a grid's titles stay, and a section after another's rows begins a run of its
			-- own (Style.List's run: a box apart, no line or label left over; a quest otherwise sat in the
			-- bosses' box, R13 hoj; an empty label's rule read as a leftover, R15)
			local cols = type(it.label) == "table" and it.label.cols or nil
			it.label = cols and { text = "", cols = cols } or nil
			it.run = n > 1 or nil
		elseif t and t ~= "" then
			said = said or t
		end
	end
	for n = l0 + 1, #out.lines do if out.lines[n].kind == "head" then out.labels[out.lines[n].text] = true end end
	for n = i0 + 1, #out.items do
		local t = text(out.items[n].label)
		if t and t ~= "" then out.labels[t] = true end
	end
	local flow = out.flow
	if #out.lines > l0 then
		local lines = {}
		for k = l0 + 1, #out.lines do lines[#lines + 1] = out.lines[k] end
		flow[#flow + 1] = { lines = lines }
	end
	for k = t0 + 1, #(out.tableLines or {}) do flow[#flow + 1] = { lines = out.tableLines[k] } end
	if #out.items > i0 then flow[#flow + 1] = { items = { i0 + 1, #out.items } } end
end

-- The game supplies the number of lines and deltas only once both pieces arrive.
-- Keep the inspect doors ahead of that variable-height block in the section's flow.
local function addGearCompare(out, sec)
	local comparisons = {}
	for i, raw in ipairs(sec.items) do
		local worn = sec.current and gearPiece(sec.current[i])
		local new = gearPiece(raw)
		if new and (not sec.current or worn) then
			comparisons[#comparisons + 1] = sec.current and { worn, new } or { new }
		end
	end
	if #comparisons == 0 then return end
	flowOf(out, function()
		local first, index = #out.items + 1, 0
		local function inspect(g)
			index = index + 1
			g.tip.compact = true
			if sec.weights then g.score = scoreOf(g, sec.weights) end
			if g.state == "pending" then out.waiting = true end
			if g.addr then
				local row = addressDoor(g.addr, g.tip[1].left, nil, "cmp:" .. index .. ":")
				row.minHeight = S.LIST_NAME_H
				if #out.items + 1 == first then row.label = "INSPECT" end
				out.items[#out.items + 1] = row
			end
		end
		for _, pair in ipairs(comparisons) do
			for _, g in ipairs(pair) do inspect(g) end
		end
	end, true)
	flowOf(out, function()
		if sec.label then out.lines[#out.lines + 1] = { kind = "head", text = sec.label:upper() } end
		local function pair(a, b)
			if sec.current and sec.weights then out.lines[#out.lines + 1] = scoreSummary(a.score, b.score) end
			if sec.current and not a.addr then
				out.lines[#out.lines + 1] = { text = a.tip[1].left, value = a.tip.kind }
				out.lines[#out.lines + 1] = { tips = { b.tip } }
				return
			end
			local deltas = sec.current and deltaOf(b, a) or nil
			out.lines[#out.lines + 1] = { tips = { a and a.tip or {}, b and b.tip or {} },
				heads = sec.current and { EQUIPPED or "Equipped", "Candidate" } or nil, deltas = deltas,
				deltaHead = deltas and #deltas > 0 and ITEM_DELTA_DESCRIPTION or nil }
		end
		if sec.current then
			for _, p in ipairs(comparisons) do pair(p[1], p[2]) end
		else
			for i = 1, #comparisons, 2 do pair(comparisons[i][1], comparisons[i + 1] and comparisons[i + 1][1]) end
		end
		if sec.weights then addWeights(out, sec.weights, comparisons) end
	end, true)
	out.hasLive = true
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
	if opts.reload and not opts.draft then flowOf(out, function() addActions(out, RELOAD) end) end
	if not spec then return out end
	-- the answer's lead, said first and above everything that supports it (WC.Lines' lead)
	if type(spec.lead) == "string" and spec.lead ~= "" then
		flowOf(out, function() out.lines[#out.lines + 1] = { kind = "lead", text = spec.lead } end)
	end

	if spec.to and (not spec.views or #spec.views == 0) and (not spec.sections or #spec.sections == 0) then
		flowOf(out, function() addPage(out, spec, true, viewKey) end)
	else
		local sections = spec.sections or {}
		local viewPage
		if spec.views and #spec.views > 0 then
			local vi = tonumber(viewKey) or 1
			vi = math.max(1, math.min(vi, #spec.views))
			out.views = {}
			for i, v in ipairs(spec.views) do
				out.views[i] = { key = i, name = v.label or ("View " .. i) }
			end
			out.viewKey = vi
			local v = spec.views[vi]
			viewPage = v.to and v
			sections = v.sections or {}
		end

		local owned = collectMarketOwned(sections, viewPage)
		if viewPage then flowOf(out, function() addPage(out, viewPage, true, nil, owned) end) end
		-- whether an earlier section lists the thing at addr (a row of it, a door to its page)
		local function listed(addr)
			local p = addr and WC.Pages.Parse(addr)
			local want = p and p.raw or addr
			for to in pairs(addr and out.at or {}) do
				local q = WC.Pages.Parse(to)
				if (q and q.raw or to) == want then return true end
			end
			return false
		end
		for i, sec in ipairs(sections) do
			local first, previousMap = #out.items + 1, out.map
			local ty = sec.kind
			-- each thing once among the answer's sections (R16 hoj-2: the Emperor a row of the compare,
			-- then his whole page embedded below it, his place said again): a whole page of a thing an
			-- earlier section lists is refused, that row being already the door to the page; a part of
			-- the page (`part`) is what the row does not say, and stays
			if ty == "page" and not sec.part and listed(sec.to) then
				out.refused = out.refused or {}
				out.refused[#out.refused + 1] = { section = i, to = sec.to, why = "listed above: its row is the door to its page" }
				ty = nil
			end
			local function addSection()
				if ty == "page" then
					addPage(out, sec, i == 1, nil, owned)
				elseif ty == "map" then addMap(out, sec)
				elseif ty == "chart" then addChart(out, sec, owned)
				elseif ty == "list" then addList(out, sec)
				elseif ty == "compare" then addCompare(out, sec)
				elseif ty == "plan" then addPlan(out, sec)
				elseif ty == "inventory" then addInventory(out, sec)
				elseif ty == "live" then addLive(out, sec, owned)
				elseif ty == "actions" and not opts.draft then addActions(out, sec, opts.openInTab)
				elseif ty == "facts" then addFacts(out, sec) end
			end
			if ty == "compare" and isGear(sec) then addGearCompare(out, sec)
			else flowOf(out, addSection, ty ~= "page") end
			local prefix = i .. "/"
			-- the section's weight in the panel's hierarchy, on each of its rows (Style.List's weight). The
			-- lead weight is one place in a panel: the first section that asks it and has rows; a later one
			-- asking it is drawn ordinary (R16 brd: every list weighted lead, so nothing stood out)
			local weight = (sec.weight == "lead" or sec.weight == "aside") and sec.weight or nil
			if weight == "lead" then
				if out.led then weight = nil elseif #out.items >= first then out.led = i end
			end
			for j = first, #out.items do
				local row = shallow(out.items[j])
				if weight then
					row.weight = weight
					if row.icon then row.iconSize = weight == "lead" and S.LEAD_ICON or S.ASIDE_ICON end
				end
				if row.key then row.key = prefix .. row.key end
				if row.mapMarkKey then row.mapMarkKey = prefix .. row.mapMarkKey end
				out.items[j] = row
			end
			if out.map and out.map ~= previousMap then
				if not out.stages then out.map = shallow(out.map) end
				for _, map in ipairs(out.stages or { out.map }) do
					for _, field in ipairs({ "marks", "stops" }) do
						local points = {}
						for j, point in ipairs(map[field] or {}) do
							points[j] = shallow(point)
							if point.key then points[j].key = prefix .. point.key end
						end
						map[field] = points
					end
				end
			end
		end
	end

	if opts.draft then
		out.draft = true
		-- Project display fields only. No row retains a destination, widget,
		-- protected press, map interaction or callback before Mail commits.
		for i, row in ipairs(out.items) do
			out.items[i] = WC.Row.Fact {
				key = row.key, label = row.label, name = row.name, detail = row.detail,
				right = row.right, icon = row.icon, atlas = row.atlas, weight = row.weight,
				cells = row.cells, facts = row.facts, parts = row.parts,
			}
		end
		-- The picture can arrive with its section. Only the saved page has
		-- pick targets, alternate stages and a destination for Guide.
		if out.map and out.map.onPick then
			out.map = shallow(out.map)
			out.map.onPick = nil
		end
		out.stages, out.placeSpot, out.address, out.hasLive = nil, nil, nil, false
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
			right = h.at and S.Ago(h.at) or "", rightSample = S.AGE_SAMPLE,
			action = { words = title, fn = function() onSelect(i) end },
		}
	end
	return { id = "panel:history", title = "Panels", items = items, lines = {} }
end
