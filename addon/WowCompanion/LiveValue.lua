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

local function itemIcon(id)
	return id and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id) or nil
end

local function yardsTo(map, x, y)
	if not (map and x and y and WC.Has and WC.Has("nav", "world")) then return nil end
	local nav = WC.Use("nav")
	local hc, ha, hb = nav.here()
	if not hc then return nil end
	local c, a, b = nav.world(map, x, y)
	if not (c and c == hc) then return nil end
	return math.sqrt((a - ha) ^ 2 + (b - hb) ^ 2)
end

-- a quest's name: the game's, else the Compendium's (it asks the game for it, and meanwhile has the
-- title other players' games were sent); with no Compendium, the game asked once. "Quest n" only while
-- nobody has one (R16 brd-3: "Quest 3981" to the panel's last frame while the Compendium named it: the
-- game sends no quest's title unasked, and the panel read the game's alone)
local askedQuest = {}
local function questTitle(id)
	local title = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)
	if not secret(title) and type(title) == "string" and title ~= "" then return title end
	local comp = WC.Has and WC.Has("compendium", "questName") and WC.Use("compendium")
	title = comp and comp.questName(id)
	if title then return title end
	if not comp and not askedQuest[id] and C_QuestLog.RequestLoadQuestByID then
		askedQuest[id] = true
		C_QuestLog.RequestLoadQuestByID(id)
	end
	return "Quest " .. id
end

-- a quest's state as a live value, with its mark (Style.QUEST: to take, to hand in, under way, done)
local function readQuest(id, label)
	if not (id and C_QuestLog) then return { label = label or "Quest", value = "…" } end
	local title = label or questTitle(id)
	if C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(id) then
		return { label = title, value = "Done", tone = "good", done = true, progress = 1, mark = S.QUEST.done }
	end
	local logIdx = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(id)
	if not logIdx then
		return { label = title, value = "Not started", tone = "dim", done = false, mark = S.QUEST.offered }
	end
	local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(id)
	local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(id) or {}
	local got, total = 0, 0
	for _, o in ipairs(objs) do
		local req = tonumber(o.numRequired) or 1
		local ful = tonumber(o.numFulfilled) or (o.finished and req or 0)
		got = got + math.min(ful, req)
		total = total + req
	end
	if complete then
		return { label = title, value = "Ready", tone = "gold", done = true, progress = 1, mark = S.QUEST.ready }
	end
	if total > 0 then
		return { label = title, value = ("%d / %d"):format(got, total), progress = got / total, done = false, mark = S.QUEST.log }
	end
	return { label = title, value = "Active", done = false, mark = S.QUEST.log }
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

local function number(value)
	if not secret(value) and type(value) == "number" then return value end
end

local function readNumber(fn, ...)
	if not fn then return end
	local ok, value = pcall(fn, ...)
	if ok then return number(value) end
end

-- The carried count includes worn gear and equipped bags.
local function equipment()
	local worn = {}
	local function at(slot)
		local id = slot and readNumber(GetInventoryItemID, "player", slot)
		if id then worn[id] = (worn[id] or 0) + 1 end
	end
	for slot = 1, 19 do at(slot) end
	for bag = 1, number(NUM_TOTAL_EQUIPPED_BAG_SLOTS) or number(NUM_BAG_SLOTS) or 0 do
		at(readNumber(C_Container and C_Container.ContainerIDToInventoryID, bag))
	end
	return worn
end

local function held(id, worn, total)
	local carried = readNumber(C_Item and C_Item.GetItemCount, id, false)
	if carried then
		local equipped = worn[id] or 0
		return { worn = equipped, bags = math.max(0, carried - equipped), bank = total and math.max(0, total - carried) }
	end
end

function LV.Held(id)
	if id then return held(id, equipment(), readNumber(C_Item and C_Item.GetItemCount, id, true)) end
end

local function contents(ids, bag)
	for slot = 1, readNumber(C_Container.GetContainerNumSlots, bag) or 0 do
		local id = readNumber(C_Container.GetContainerItemID, bag, slot)
		if id then ids[id] = true end
	end
end

function LV.BankItems()
	local ok, tabs = pcall(C_Bank.FetchPurchasedBankTabIDs, Enum.BankType.Character)
	if not ok or secret(tabs) or not tabs then return end
	local ids = {}
	for _, bag in ipairs(tabs) do
		if secret(bag) then return end
		contents(ids, bag)
	end
	return ids
end

function LV.HeldItems(bank)
	local ids, worn, out = {}, equipment(), {}
	for bag = 0, number(NUM_TOTAL_EQUIPPED_BAG_SLOTS) or number(NUM_BAG_SLOTS) or 0 do contents(ids, bag) end
	for id in pairs(bank or {}) do ids[id] = true end
	for id in pairs(ids) do
		out[id] = held(id, worn, readNumber(C_Item and C_Item.GetItemCount, id, true))
	end
	return out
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
		local live = person.me and LV.Held(id)
		people[#people + 1] = { name = person.name, me = person.me, bags = live and live.bags or (person.seen and (row.bags or 0)),
			bagsAt = not live and person.seen, bank = person.bankAt and (row.bank or 0), bankAt = person.bankAt,
			mail = person.mailAt and (row.mail or 0), mailAt = person.mailAt }
	end
	return people
end

local function countReading(spec)
	local id = spec.id
	local bank = spec.kind == "bank_count"
	local have, age
	if bank then
		local bankState = WC.Has and WC.Has("compendium", "bankState") and WC.Use("compendium").bankState()
		if not (bankState and bankState.open) then
			for _, person in ipairs(LV.Inventory(id)) do
				if person.me then have, age = person.bank, person.bankAt and S.Ago(person.bankAt) break end
			end
		end
		if have == nil and bankState then
			local h = LV.Held(id)
			have, age = h and h.bank, bankState.age
		end
	else
		local held = LV.Held(id)
		have = held and held.bags
	end
	local value, progress, done, rows
	if have ~= nil then
		value, progress, done = countWithNeed(have, spec.need)
		if age then
			rows = {
				{ label = itemLabel(id, spec.label), value = value, progress = progress,
					tone = done and "good" or nil, icon = itemIcon(id) },
				{ label = "Bank read", value = age, tone = "dim" },
			}
		end
	end
	return { label = itemLabel(id, spec.label), value = value or "Not recorded", progress = progress,
		done = done, tone = have == nil and "dim" or (done and "good"), icon = itemIcon(id), age = age, rows = rows }
end

function LV.Read(spec)
	if type(spec) ~= "table" then return { label = "", value = "" } end
	local kind = spec.kind
	local id = spec.id
	local label = spec.label

	if kind == "bag_count" or kind == "bank_count" then return countReading(spec) end

	if kind == "gold" then
		local copper = GetMoney and GetMoney() or 0
		local prog = spec.need and spec.need > 0 and math.min(1, copper / spec.need) or nil
		return { label = label or "Gold", value = S.Money(copper), progress = prog, done = spec.need and copper >= spec.need or nil }
	end

	if kind == "currency" then
		local cid = tonumber(id)
		local info = cid and C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(cid)
		if not info then return { label = label or "Currency", value = "…" } end
		local val, prog, done = countWithNeed(info.quantity or 0, spec.need or (info.maxQuantity and info.maxQuantity > 0 and info.maxQuantity or nil))
		return { label = label or info.name or "Currency", value = val, progress = prog, done = done, icon = info.iconFileID }
	end

	if kind == "spell_cd" or kind == "item_cd" then
		local key, start, dur, name, icon = tonumber(id)
		if kind == "spell_cd" then
			name = label or (key and known(C_Spell.GetSpellName(key))) or ("Spell " .. tostring(id or ""))
			icon = key and known(C_Spell.GetSpellTexture(key))
			local info = key and C_Spell.GetSpellCooldown(key)
			if not secret(info) and info then start, dur = number(info.startTime), number(info.duration) end
		else
			name, icon = itemLabel(key, label), itemIcon(key)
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
		local cur = UnitXP and UnitXP("player") or 0
		local mx = UnitXPMax and UnitXPMax("player") or 0
		local lvl = UnitLevel and UnitLevel("player") or 0
		if mx > 0 then
			return { label = label or ("Level " .. lvl), value = ("%d%%"):format(math.floor(cur / mx * 100)),
				progress = math.min(1, cur / mx) }
		end
		return { label = label or ("Level " .. lvl), value = "Max" }
	end

	if kind == "reputation" then
		local fid = tonumber(id)
		local data = fid and C_Reputation and C_Reputation.GetFactionDataByID and C_Reputation.GetFactionDataByID(fid)
		if data then
			local cur = (data.currentStanding or 0) - (data.currentReactionThreshold or 0)
			local span = (data.nextReactionThreshold or 0) - (data.currentReactionThreshold or 0)
			local val = span > 0 and ("%s / %s"):format(S.Count(cur), S.Count(span)) or tostring(data.currentStanding or "")
			return { label = label or data.name or "Reputation", value = val, progress = span > 0 and math.min(1, math.max(0, cur / span)) or nil }
		end
		return { label = label or "Reputation", value = "…" }
	end

	if kind == "distance" then
		local map, x, y = spec.map, spec.x, spec.y
		local name = label
		local address = type(spec.target) == "string" and WC.Pages.Parse(spec.target)
		local kind = address and address.kind == "thing" and address.sub
		local target = address and tonumber(address.arg)
		if not map and target and (kind == "npc" or kind == "object") and WC.Has("itemSource", kind) then
			local info = WC.Use("itemSource")[kind](target)
			local spot = info and info.spawns and info.spawns[1]
			if spot then map, x, y = spot.map, spot.x, spot.y end
			name = name or (info and info.name)
		end
		local yd = yardsTo(map, x, y)
		return { label = name or "Distance", value = yd and S.Yards(math.floor(yd + 0.5)) or "Distance unavailable" }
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
		local item = mk and mk.item(iid, spec.house)
		local icon = itemIcon(iid)
		local firstLabel = label or "Lowest"
		local value = "No scan"
		local rows
		if item and item.taken then
			value = item.floor and S.Money(item.floor) or "No listings"
			rows = { { kind = "price", label = firstLabel, value = value, icon = icon } }
			if item.floor and item.listed ~= nil then
				rows[#rows + 1] = { kind = "listed", label = "Listed", value = S.Count(item.listed) }
			end
			local age = S.Ago(item.taken)
			rows[#rows + 1] = { kind = "scan_age", label = "Read", value = item.house and (item.house .. ", " .. age) or age }
		end
		return { label = firstLabel, value = value, icon = icon, rows = rows }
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
		local link = slotID and GetInventoryItemLink and GetInventoryItemLink("player", slotID)
		local itemID = slotID and GetInventoryItemID and GetInventoryItemID("player", slotID)
		return { label = label or "Equipped", value = link or (itemID and itemLabel(itemID)) or "Empty",
			icon = itemIcon(itemID) }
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
