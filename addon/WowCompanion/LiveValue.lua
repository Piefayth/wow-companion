-- Live panel readings from the client and installed capabilities.
local S = WC.Style

WC.LiveValue = WC.LiveValue or {}
local LV = WC.LiveValue
local secret = issecretvalue or function() return false end
local function known(value)
	if not secret(value) then return value end
end

local function durationText(sec)
	sec = math.max(0, math.floor(sec + 0.5))
	if sec < 60 then return ("%ds"):format(sec) end
	if sec < 3600 then
		local m = math.floor(sec / 60)
		local s = sec % 60
		return s > 0 and ("%dm %ds"):format(m, s) or ("%dm"):format(m)
	end
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	return m > 0 and ("%dh %dm"):format(h, m) or ("%dh"):format(h)
end
LV.Duration = durationText

local function countWithNeed(have, need)
	if need and need > 0 then
		return ("%s / %s"):format(S.Count(have), S.Count(need)), math.min(1, have / need), have >= need
	end
	return S.Count(have), nil, nil
end

local function itemLabel(id, fallback)
	local name = id and WC.ItemName and WC.ItemName(id)
	return fallback or name or ("Item " .. tostring(id or ""))
end

-- The second return distinguishes an observed empty slot from a restricted read.
local function observe(fn, ...)
	if not fn then return nil, false end
	local ok, v = pcall(fn, ...)
	if ok and not secret(v) then return v, true end
	return nil, false
end

local function number(value)
	if not secret(value) and type(value) == "number" then return value end
end

local function readNumber(fn, ...)
	return number(observe(fn, ...))
end

function WC.YardsBetween(c, a, b, hc, ha, hb)
	if not (known(c) and known(hc) and c == hc and number(a) and number(b) and number(ha) and number(hb)) then
		return nil, "unavailable"
	end
	return math.sqrt((a - ha) ^ 2 + (b - hb) ^ 2), "ready"
end

function WC.YardsTo(map, x, y)
	local nav = WC.Use("nav")
	if not (map and x and y and nav and nav.world and nav.here) then return nil, "unavailable" end
	local c, a, b = nav.world(map, x, y)
	return WC.YardsBetween(c, a, b, nav.here())
end

function LV.LocationLabel(kind)
	if kind=="reference" then return "Reference baseline (unverified)" end
	if kind=="area" then return "Search area" end
end

function LV.Distance(spot)
	if not spot then return end
	local label = LV.LocationLabel(spot.locationKind)
	local yd = spot.yards or WC.YardsTo(spot.map,spot.x,spot.y)
	local words = yd and WC.Style.Yards(math.floor(yd + 0.5))
	if label and words then return label.." · "..words end
	return label or words
end

-- a quest's name: the game's, else the Compendium's (it asks the game for it, and meanwhile has the
-- title other players' games were sent); with no Compendium, the game asked once. "Quest n" only while
-- nobody has one (R16 brd-3: "Quest 3981" to the panel's last frame while the Compendium named it: the
-- game sends no quest's title unasked, and the panel read the game's alone)
local askedQuest = {}
local function questTitle(id)
	local title = observe(C_QuestLog.GetTitleForQuestID, id)
	if type(title) == "string" and title ~= "" then return title end
	local comp = WC.Has and WC.Has("compendium", "questName") and WC.Use("compendium")
	title = comp and comp.questName(id)
	if title then return title end
	if not comp and not askedQuest[id] and C_QuestLog.RequestLoadQuestByID then
		askedQuest[id] = true
		C_QuestLog.RequestLoadQuestByID(id)
	end
	return "Quest " .. id
end

function WC.QuestState(id)
	local q = C_QuestLog
	local at = time()
	if not (id and q) then return nil, "unavailable", at end
	local done = observe(q.IsQuestFlaggedCompleted, id)
	if done == true then return "turnedin", "ready", at end
	local index, readable = observe(q.GetLogIndexForQuestID, id)
	if not readable or done ~= false then return nil, "unavailable", at end
	if not index or index == 0 then return nil, "completed-empty", at end
	-- The log index is evidence of membership even when readiness is restricted.
	if not number(index) or index < 1 then return nil, "unavailable", at end
	local complete = observe(q.IsComplete, id)
	if type(complete) ~= "boolean" then return nil, "unavailable", at, index end
	if complete then return "complete", "ready", at, index end
	return "accepted", "ready", at, index
end

local function progress(id)
	local objs = observe(C_QuestLog.GetQuestObjectives, id)
	if not objs then return end
	local got, total = 0, 0
	for _, o in ipairs(objs) do
		if secret(o) then return end
		local req = number(o.numRequired)
		local ful = number(o.numFulfilled)
		if not (req and ful) then return end
		got, total = got + math.min(ful, req), total + req
	end
	if total > 0 then return ("%d / %d"):format(got, total), got / total end
end

local function readQuest(id, label)
	local state, status, at, index = WC.QuestState(id)
	local r = { label = label or (id and C_QuestLog and questTitle(id)) or "Quest",
		state = state, status = status, at = at, done = false, mark = index and S.QUEST.log }
	if state == "turnedin" then
		r.value, r.tone, r.done, r.progress, r.mark = "Done", "good", true, 1, S.QUEST.done
	elseif state == "complete" then
		r.value, r.tone, r.progress, r.mark = "Ready", "gold", 1, S.QUEST.ready
	elseif state == "accepted" then
		r.value, r.progress = progress(id)
		r.value = r.value or "Active"
	elseif status == "completed-empty" then
		r.value, r.tone, r.mark = "Not in log", "dim", S.QUEST.offered
	else
		r.value, r.tone, r.done = "Unavailable", "dim", nil
	end
	return r
end

function WC.Professions()
	local rows, complete = {}, true
	local function collect(...)
		for i = 1, select("#", ...) do
			local index = select(i, ...)
			if secret(index) then complete = false
			elseif index then
				local ok, name, _, rank, maxRank, _, _, line = pcall(GetProfessionInfo, index)
				if ok and not secret(name) and not secret(rank) and not secret(maxRank) and not secret(line) and name and rank and maxRank then
					rows[#rows + 1] = { name = name, rank = rank, max = maxRank, line = line }
				else complete = false end
			end
		end
	end
	if GetProfessions and GetProfessionInfo then collect(GetProfessions()) else complete = false end
	return rows, complete
end

local function readSkill(id, label)
	local line = tonumber(id)
	local rows, complete = WC.Professions()
	for _, p in ipairs(rows) do
		if (line and p.line == line) or (type(id) == "string" and p.name:lower() == id:lower()) then
			return { label = label or p.name, value = ("%d / %d"):format(p.rank, p.max), progress = p.max > 0 and p.rank / p.max or nil }
		end
	end
	if not label and line and C_TradeSkillUI then
		local ok, name = pcall(C_TradeSkillUI.GetTradeSkillDisplayName, line)
		if ok and not secret(name) then label = name end
	end
	return { label = label or tostring(id or "Skill"), value = complete and "Unlearned" or "…", tone = "dim" }
end

local function readAura(id, label)
	local spellID = tonumber(id)
	local name = label or (spellID and C_Spell and C_Spell.GetSpellName and known(C_Spell.GetSpellName(spellID))) or tostring(id or "Aura")
	if not (C_UnitAuras and spellID) then return { label = name, value = "…" } end
	local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
	if not ok or secret(aura) then return { label = name, value = "…" } end
	if not aura then
		return { label = name, value = "Missing", tone = "dim", done = false }
	end
	if secret(aura.expirationTime) or secret(aura.duration) then
		return { label = name, value = "Active", tone = "good", done = true }
	end
	local exp = aura.expirationTime or 0
	if exp > 0 then
		local rem = exp - GetTime()
		if rem > 0 then
			local dur = aura.duration or 0
			return { label = name, value = durationText(rem), progress = dur > 0 and math.min(1, rem / dur) or nil, tone = "good", done = true }
		end
	end
	return { label = name, value = "Active", tone = "good", done = true }
end

-- Counts include worn gear and equipped bags. A partial slot list cannot
-- partition a carried total. Bank counts require their own observation.
local function bagCount()
	return number(NUM_TOTAL_EQUIPPED_BAG_SLOTS) or number(NUM_BAG_SLOTS)
end

local function equipment()
	local worn = {}
	local function at(slot)
		if not slot then return false end
		local id, ok = observe(GetInventoryItemID, "player", slot)
		if not ok or (id ~= nil and not number(id)) then return false end
		if id then worn[id] = (worn[id] or 0) + 1 end
		return true
	end
	for slot = 1, 19 do if not at(slot) then return end end
	local n = bagCount()
	if not n then return end
	for bag = 1, n do
		if not at(readNumber(C_Container and C_Container.ContainerIDToInventoryID, bag)) then return end
	end
	return worn
end

local function atBank()
	local banker = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker
	return banker and observe(C_PlayerInteractionManager and C_PlayerInteractionManager.IsInteractingWithNpcOfType, banker)
end

local function bankTabs()
	return C_Bank and Enum and Enum.BankType and observe(C_Bank.FetchPurchasedBankTabIDs, Enum.BankType.Character)
end

local function bankTime()
	if atBank() then
		LV.bankAt = nil
		local tabs = bankTabs()
		if not tabs then return end
		for _, bag in ipairs(tabs) do
			if not number(bag) or (readNumber(C_Container and C_Container.GetContainerNumSlots, bag) or 0) <= 0 then return end
		end
		LV.bankAt = time()
		return LV.bankAt, "bank"
	end
	if LV.bankAt then return LV.bankAt, "snapshot" end
end

local function quantity(n, source, at)
	return { count = n, source = source, at = at, complete = n ~= nil,
		status = n == nil and "unavailable" or n == 0 and "completed-empty" or "ready" }
end

function LV.Carried(id)
	return readNumber(C_Item and C_Item.GetItemCount, id, false)
end

-- A positive observation proves ownership. Absence needs bank coverage too.
function LV.Owned(id)
	local n = readNumber(C_Item and C_Item.GetItemCount, id, true)
	if n and n > 0 then return true end
	if n == 0 and bankTime() then return false end
end

local function holdings(id, worn)
	local now = time()
	local carried = LV.Carried(id)
	local equipped = worn and (worn[id] or 0)
	local bags = carried and equipped and carried >= equipped and carried - equipped or nil
	local at, source = bankTime()
	local total = carried and readNumber(C_Item.GetItemCount, id, true)
	local n = total and total >= carried and total - carried or nil
	local bank = quantity(at and n, source or "bank", at)
	-- A positive cached delta is evidence of holdings. It cannot certify an empty bank.
	if not at and n and n > 0 then
		bank = { count = n, source = "cache", at = now, complete = false, status = "partial" }
	end
	return { carried = quantity(carried, "carried", now), equipped = quantity(equipped, "equipment", now),
		bags = quantity(bags, "bags", now), bank = bank }
end

function LV.Holdings(id) return holdings(id, equipment()) end

-- Compact projection for item catalogues which compare both quantities.
local function counts(h)
	if h.bags.complete then return { worn = h.equipped.count, bags = h.bags.count, bank = h.bank.count } end
end
function LV.Held(id)
	if id then return counts(LV.Holdings(id)) end
end

local function contents(ids, bag, bank)
	local n = readNumber(C_Container and C_Container.GetContainerNumSlots, bag)
	if not n or n < 0 or (bank or bag == 0) and n == 0 then return false end
	for slot = 1, n do
		local id, ok = observe(C_Container.GetContainerItemID, bag, slot)
		if not ok then return false end
		if id then ids[id] = true end
	end
	return true
end

function LV.BankItems()
	local tabs = bankTabs()
	if not tabs then return nil, "unavailable" end
	local ids = {}
	for _, bag in ipairs(tabs) do
		if not number(bag) or not contents(ids, bag, true) then return nil, "unavailable" end
	end
	if atBank() then LV.bankAt = time() end
	return ids, next(ids) and "ready" or "completed-empty"
end

function LV.HeldItems(bank)
	local ids, worn, out = {}, equipment(), {}
	local n = bagCount()
	if not (n and worn) then return out, "unavailable" end
	for bag = 0, n do if not contents(ids, bag) then return out, "unavailable" end end
	for id in pairs(bank or {}) do ids[id] = true end
	for id in pairs(ids) do
		out[id] = counts(holdings(id, worn))
		if not out[id] then return {}, "unavailable" end
	end
	return out, next(out) and "ready" or "completed-empty"
end

-- Count omits zero holders and includes sent mail in its mail total. List supplies
-- the observation dates. Mail cannot be split into inbox and transit.
function LV.Inventory(id)
	local alts = WC.Alts
	local people = {}
	if not (alts and alts.Count and alts.List) then return people end
	local _, counts = alts.Count(id)
	local byName = {}
	for _, row in ipairs(counts) do byName[row.name] = row end
	for _, person in ipairs(alts.List()) do
		local row = byName[person.name] or {}
		local personRow = { name = person.name, me = person.me, bags = person.seen and (row.bags or 0),
			bagsAt = person.seen, bank = person.bankAt and (row.bank or 0), bankAt = person.bankAt,
			mail = person.mailAt and (row.mail or 0), mailAt = person.mailAt }
		if person.me then
			local h = LV.Holdings(id)
			local market = WC.Has and WC.Has("market", "letters") and WC.Use("market")
			if market then
				local _, _, _, status = market.letters()
				if status == "new" or status == "pending" or status == "partial" then
					personRow.mail, personRow.mailAt = nil, nil
				end
			end
			personRow.bags, personRow.bagsAt, personRow.worn = h.bags.count, nil, h.equipped.count
			personRow.carried = h.carried.count
			if h.bank.source == "bank" and h.bank.at or (h.bank.complete and (not person.bankAt or h.bank.at >= person.bankAt)) then
				personRow.bank, personRow.bankAt = h.bank.count, h.bank.source == "snapshot" and h.bank.at or nil
			end
		end
		people[#people + 1] = personRow
	end
	return people
end

local function countReading(spec)
	local id = spec.id
	local bank = spec.kind == "bank_count"
	local h = LV.Holdings(id)
	local have, age, at = h.bags.count, nil, h.bags.at
	if bank then
		have = h.bank.complete and h.bank.count or nil
		at = h.bank.at
		if h.bank.source == "snapshot" then age = S.Ago(at) end
		for _, person in ipairs(LV.Inventory(id)) do
			if person.me then
				have, at = person.bank, person.bankAt or at
				age = person.bankAt and S.Ago(person.bankAt)
				break
			end
		end
	end
	local value, progress, done, rows
	if have ~= nil then
		value, progress, done = countWithNeed(have, spec.need)
		if age then
			rows = {
				{ label = itemLabel(id, spec.label), value = value, progress = progress,
					tone = done and "good" or nil, icon = WC.ItemIcon(id) },
				{ label = "Bank read", value = age, tone = "dim" },
			}
		end
	end
	return { label = itemLabel(id, spec.label), value = value or "Not recorded", progress = progress,
		status = have == nil and "unavailable" or have == 0 and "completed-empty" or "ready", at = at,
		done = done, tone = have == nil and "dim" or (done and "good"), icon = WC.ItemIcon(id), age = age, rows = rows }
end

local function unavailable(label)
	return { label = label, value = "Unavailable", status = "unavailable", tone = "dim" }
end

function LV.Read(spec, visible)
	if type(spec) ~= "table" then return { label = "", value = "" } end
	local kind = spec.kind
	local id = spec.id
	local label = spec.label

	if kind == "bag_count" or kind == "bank_count" then return countReading(spec) end

	if kind == "gold" then
		local copper = readNumber(GetMoney)
		if not copper then return { label = label or "Gold", value = "Unavailable" } end
		local prog = spec.need and spec.need > 0 and math.min(1, copper / spec.need) or nil
		return { label = label or "Gold", value = S.Money(copper), progress = prog, done = spec.need and copper >= spec.need or nil }
	end

	if kind == "currency" then
		local cid = tonumber(id)
		local info = cid and C_CurrencyInfo and observe(C_CurrencyInfo.GetCurrencyInfo, cid)
		label = label or (info and known(info.name)) or "Currency"
		local have = info and number(info.quantity)
		if not have then return unavailable(label) end
		local val, prog, done = countWithNeed(have, spec.need or number(info.maxQuantity))
		return { label = label, value = val, progress = prog, done = done, icon = known(info.iconFileID) }
	end

	if kind == "spell_cd" or kind == "item_cd" then
		local key, start, dur, name, icon = tonumber(id)
		if kind == "spell_cd" then
			name = label or (key and known(C_Spell.GetSpellName(key))) or ("Spell " .. tostring(id or ""))
			icon = key and known(C_Spell.GetSpellTexture(key))
			local info = key and C_Spell.GetSpellCooldown(key)
			if not secret(info) and info then start, dur = number(info.startTime), number(info.duration) end
		else
			name, icon = itemLabel(key, label), WC.ItemIcon(key)
			if key and C_Item and C_Item.GetItemCooldown then
				start, dur = C_Item.GetItemCooldown(key)
				start, dur = number(start), number(dur)
			end
		end
		if not start or not dur then return { label = name, value = "…", icon = icon } end
		local rem = start + dur - GetTime()
		if start > 0 and dur > 0 and rem > 0 then
			return { label = name, value = durationText(math.ceil(rem)), progress = math.max(0, 1 - rem / dur), icon = icon }
		end
		return { label = name, value = "Ready", tone = "good", done = true, icon = icon }
	end

	if kind == "aura" then
		return readAura(id, label)
	end

	if kind == "quest" then
		return readQuest(tonumber(id), label)
	end

	if kind == "skill" then
		return readSkill(id, label)
	end

	if kind == "xp" then
		local lvl = readNumber(UnitLevel, "player")
		label = label or (lvl and lvl > 0 and "Level " .. lvl) or "XP"
		if lvl and lvl > 0 and lvl == readNumber(GetMaxPlayerLevel) then return { label = label, value = "Max" } end
		local cur, mx = readNumber(UnitXP, "player"), readNumber(UnitXPMax, "player")
		if not (cur and mx and mx > 0) then return unavailable(label) end
		return { label = label, value = ("%d%%"):format(math.floor(cur / mx * 100)), progress = math.min(1, cur / mx) }
	end

	if kind == "reputation" then
		local fid = tonumber(id)
		local data = fid and C_Reputation and observe(C_Reputation.GetFactionDataByID, fid)
		label = label or (data and known(data.name)) or "Reputation"
		local standing = data and number(data.currentStanding)
		if not standing then return unavailable(label) end
		local low, high = number(data.currentReactionThreshold), number(data.nextReactionThreshold)
		if not (low and high and high > low) then return { label = label, value = S.Count(standing) } end
		local cur, span = standing - low, high - low
		return { label = label, value = ("%s / %s"):format(S.Count(cur), S.Count(span)),
			progress = math.min(1, math.max(0, cur / span)) }
	end

	if kind == "distance" then
		local spot,name = spec,label
		local address = type(spec.target) == "string" and WC.Pages.Parse(spec.target)
		local sub = address and address.kind == "thing" and address.sub
		local target = address and tonumber(address.arg)
		if not spec.map and target and (sub == "npc" or sub == "object") and WC.Has("itemSource", sub) then
			local info = WC.Use("itemSource")[sub](target)
			name = name or (info and info.name)
			if info and info.pending then return {label=name or "Distance",value="Finding location",pending=true} end
			spot = info and info.spawns and info.spawns[1]
		end
		return { label = name or "Distance", value = LV.Distance(spot) or "Distance unavailable" }
	end

	if kind == "zone" then
		local zone = GetZoneText and GetZoneText() or ""
		local sub = GetSubZoneText and GetSubZoneText() or ""
		local text = sub ~= "" and (zone ~= "" and (zone .. ", " .. sub) or sub) or zone
		return { label = label or "Location", value = text ~= "" and text or "…" }
	end

	if kind == "price" then
		local iid = tonumber(id)
		local mk = iid and WC.Has("market", "item") and WC.Use("market")
		local icon = WC.ItemIcon(iid)
		local firstLabel = label or "Lowest"
		local live, liveState
		if mk and mk.livePrice then
			live, liveState = mk.livePrice(iid, spec.house)
		end
		local pending = liveState == "searching"
		if visible and liveState == "needed" then
			pending = mk.search({ iid }, nil, visible)
		end
		local item = live or mk and mk.item(iid, spec.house)
		local at = item and (item.at or item.taken)
		local value = pending and "Searching" or liveState == "failed" and "Failed" or "No scan"
		local listed, read = "—", "—"
		if at then
			if item.floor then value = S.Money(item.floor)
			elseif (item.bidOnly or 0) > 0 then value = "Bid only"
			else value = "No listings" end
			if live and not live.full then value = item.floor and "Partial " .. value or "Partial" end
			if item.listed then listed = S.Count(item.listed) end
			read = (item.house and item.house .. ", " or "") .. S.Ago(at)
		end
		return { label = firstLabel, value = value, icon = icon, pending = pending or nil, rows = {
			{ kind = "price", label = firstLabel, value = value, icon = icon },
			{ kind = "listed", label = "Listed", value = listed },
			{ kind = "scan_age", label = "Read", value = read },
		} }
	end

	if kind == "scan_age" then
		local mk = WC.Has and WC.Has("market", "scanAge") and WC.Use("market")
		local age = mk and mk.scanAge and mk.scanAge(spec.house)
		return { label = label or "Last scan", value = age and S.Ago(age) or "No scan" }
	end

	if kind == "countdown" then
		local target = tonumber(spec.target) or 0
		local rem = target - time()
		if rem <= 0 then
			return { label = label or "Timer", value = "Ready", tone = "good", done = true }
		end
		return { label = label or "Timer", value = durationText(rem) }
	end

	if kind == "bag_free" then
		local free = C_Container and C_Container.CalculateTotalNumberOfFreeBagSlots and C_Container.CalculateTotalNumberOfFreeBagSlots()
		return { label = label or "Free bag slots", value = free and S.Count(free) or "…" }
	end

	if kind == "equipped" then
		local slotID = tonumber(id)
		local link = slotID and observe(GetInventoryItemLink, "player", slotID)
		local itemID, ok = observe(GetInventoryItemID, "player", slotID)
		return { label = label or "Equipped", value = link or (itemID and itemLabel(itemID)) or (ok and "Empty" or "Unavailable"),
			icon = WC.ItemIcon(itemID) }
	end

	if kind == "errand" then
		local er = WC.Has and WC.Has("errands", "get") and WC.Use("errands")
		local e = er and er.get and er.get(tonumber(id))
		if e then
			local st = er.state and er.state(e)
			return { label = label or e.text or "Errand", value = st and st.words or (e.doneAt and "Done" or "Open"),
				tone = e.doneAt and "good" or st and st.tone == "gold" and "gold" or nil, done = e.doneAt ~= nil }
		end
		return { label = label or "Errand", value = "…" }
	end

	return { label = label or tostring(kind or ""), value = "" }
end
