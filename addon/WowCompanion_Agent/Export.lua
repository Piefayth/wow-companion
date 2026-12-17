-- WowCompanion_Agent: the context export the agent reads after a reload, written into
-- SavedVariables at every reload and logout, its sections written by one writer for the
-- save and for a live read alike (WowCompanion_ExportText(name): that section as it is
-- now, for the strip); and the form notes the reach section rests on
-- (AgentStore "spellForms", per character by GUID). An addon that needs the Agent adds
-- a section with WC.Export.Section.

-- the character's forms or stances, from the game (none for most classes):
-- names in bar order, and a set of the names
local function shapeshiftForms()
	local names, set = {}, {}
	for i = 1, (GetNumShapeshiftForms and GetNumShapeshiftForms() or 0) do
		local _, _, _, spellID = GetShapeshiftFormInfo(i)
		local info = spellID and C_Spell.GetSpellInfo(spellID)
		if info and info.name then names[#names + 1] = info.name set[info.name] = true end
	end
	return names, set
end

local chords = WC.Chords
local LAST_ACTION_SLOT = chords.LAST_ACTION_SLOT
local actionFrames = chords.actionFrames
local barModifier = chords.barModifier
local bookEntries = chords.bookEntries
local chordFor = chords.chordFor
local slotHas = chords.slotHas
local spellName = chords.spellName
local effectiveModules = WC.AgentStore.Modules
local newline = string.char(10)
-- every section in order, the Agent's then those added (WC.Export.Section):
-- { name, fn(line, part) }
local sections = {}
local function section(name, fn) sections[#sections + 1] = { name = name, fn = fn } end

-- What the bags hold, one line per item (stacks summed)
local function bagLines(line)
	local seen, order = {}, {}
	line("-- item (id) xcount @bag:slot..., flags: quest, spare bag, grey (junk), soulbound")
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID then
				local e = seen[info.itemID]
				if not e then
					e = { id = info.itemID, name = info.itemName, n = 0, at = {}, flags = {} }
					local _, _, _, loc, _, class = C_Item.GetItemInfoInstant(info.itemID)
					local q = C_Container.GetContainerItemQuestInfo(bag, slot)
					if q and (q.isQuestItem or q.questID) then e.flags[#e.flags + 1] = "quest" end
					if class == 1 and loc == "INVTYPE_BAG" then e.flags[#e.flags + 1] = "spare bag" end
					if info.quality == 0 then e.flags[#e.flags + 1] = "grey" end
					if info.isBound then e.flags[#e.flags + 1] = "soulbound" end
					seen[info.itemID] = e
					order[#order + 1] = e
				end
				e.n = e.n + (info.stackCount or 1)
				e.at[#e.at + 1] = bag .. ":" .. slot
			end
		end
	end
	for _, e in ipairs(order) do
		line(("%s (%d) x%d @%s%s"):format(e.name or WC.ItemName(e.id), e.id, e.n,
			table.concat(e.at, ","), #e.flags > 0 and (", " .. table.concat(e.flags, ", ")) or ""))
	end
	if #order == 0 then line("(empty)") end
end

local function noteForms()
	if InCombatLockdown() then
		return
	end
	local forms = WC.AgentStore.Table("spellForms")
	local guid = UnitGUID("player")
	forms[guid] = forms[guid] or {}
	local store = forms[guid]
	local form = tostring(GetShapeshiftForm and GetShapeshiftForm() or 0)
	for _, entry in ipairs(bookEntries()) do
		local key = tostring(entry.id)
		local known = store[key] or { forms = {} }
		known.name = known.name or entry.name
		known.passive = entry.passive
		known.flyout = entry.flyout
		local override = entry.override
		if (not override or override == 0) and C_Spell and C_Spell.GetOverrideSpell then
			local ok, id = pcall(C_Spell.GetOverrideSpell, entry.id)
			override = ok and id or nil
		end
		local shown = entry.name
		if override and override ~= 0 and override ~= entry.id then
			shown = spellName(override) or shown
		else
			override = nil
		end
		known.forms[form] = { id = override or entry.id, name = shown }
		store[key] = known
	end
end

local function trim(text)
	return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function reachLines(line, frames)
	WC.Safely("noting forms", noteForms)
	local forms = WC.AgentStore.Get("spellForms")
	local store = forms and forms[UnitGUID("player")] or {}
	local where = {}
	local function reach(name, place)
		if type(name) == "string" and name ~= "" then
			local key = name:lower()
			where[key] = where[key] or place
		end
	end
	-- a slot counts if it is drawn now or sits on a gamepad bar or form page
	local function pageOf(slot)
		local drawn = frames and frames[slot]
		if drawn and drawn.visible then
			return tostring(drawn.label)
		end
		if (slot >= 181 and slot <= 208) or (slot >= 265 and slot <= 288) then
			return "slot " .. slot .. " (form page)"
		end
	end
	local function fromMacroBody(body, place)
		for verb, rest in (body or ""):gmatch("/(%a+)%s+([^\n]+)") do
			verb = verb:lower()
			if verb == "cast" or verb == "use" or verb == "castsequence" then
				rest = rest:gsub("%b[]", "")
				for name in rest:gmatch("[^,;]+") do
					name = trim(name):gsub("^reset=%S+%s*", ""):gsub("^!", "")
					reach(trim(name), place)
				end
			end
		end
	end
	for slot = 1, LAST_ACTION_SLOT do
		local place = pageOf(slot)
		if place and HasAction(slot) then
			local kind, id = GetActionInfo(slot)
			if kind == "spell" then
				local held = spellName(id)
				reach(held, place)
				-- a slot holding the base spell fires its form's version too. The slot
				-- reports whichever version the current form shows: match on the
				-- shared base spell, or on the name with a "(Form)" suffix
				local function baseOf(spell)
					local ok, base = pcall(C_SpellBook.FindBaseSpellByID, spell)
					return ok and base or spell
				end
				local heldBase = C_SpellBook and C_SpellBook.FindBaseSpellByID and baseOf(id) or id
				-- "Name (Form)" in one form shares its stem with the other forms' twins
				local stem = held and held:gsub("%s*%b()$", "")
				local prefix = stem and (stem:lower() .. " (")
				for key, known in pairs(store) do
					local match = tonumber(key) == id
					for _, variant in pairs(known.forms or {}) do
						if variant.id == id then match = true end
						if variant.id and C_SpellBook and C_SpellBook.FindBaseSpellByID
							and baseOf(variant.id) == heldBase then
							match = true
						end
						if prefix and type(variant.name) == "string"
							and variant.name:lower():sub(1, #prefix) == prefix then
							match = true
						end
					end
					if match then
						for _, variant in pairs(known.forms or {}) do
							reach(variant.name, place)
						end
					end
				end
			elseif kind == "macro" then
				-- a macro with #showtooltip reports its spell's ID here, not its
				-- index, so find it by the name the slot shows
				-- and that spell is what the macro casts now, so it counts as reached
				if id and spellName(id) then
					reach(spellName(id), place .. " via macro")
				end
				local index = id
				local named = GetActionText and GetActionText(slot)
				if named and GetMacroIndexByName then
					local found = GetMacroIndexByName(named)
					if found and found > 0 then index = found end
				end
				local _, _, body = GetMacroInfo(index)
				fromMacroBody(body, place .. " via macro")
			end
		end
	end
	local wheels = {}
	if WCWheel then WCWheel.Each(function(name, def) wheels[name] = def end) end
	for wheel, def in pairs(wheels) do
		for _, slot in ipairs(def.slots or {}) do
			if slot.spell then
				local name = tonumber(slot.spell) and spellName(tonumber(slot.spell)) or tostring(slot.spell)
				reach(name, "wheel " .. wheel)
			elseif slot.macro then
				local _, _, body = GetMacroInfo(slot.macro)
				fromMacroBody(body, "wheel " .. wheel .. " via macro")
			elseif slot.macrotext then
				fromMacroBody(slot.macrotext, "wheel " .. wheel)
			end
		end
	end

	local keys = {}
	for key in pairs(store) do keys[#keys + 1] = key end
	table.sort(keys, function(a, b) return (store[a].name or "") < (store[b].name or "") end)
	local rows, missing, done, formsSeen = {}, {}, {}, {}
	for _, key in ipairs(keys) do
		local known = store[key]
		local variants = {}
		for form, variant in pairs(known.forms or {}) do
			formsSeen[form] = true
			variants[#variants + 1] = ("form %s: %s (%s)"):format(form, variant.name, tostring(variant.id))
		end
		table.sort(variants)
		if not known.passive then
			local names = {}
			for _, variant in pairs(known.forms or {}) do
				if not done[variant.name] then
					done[variant.name] = true
					names[#names + 1] = variant.name
				end
			end
			table.sort(names)
			for _, name in ipairs(names) do
				local at = where[name:lower()]
				if not at and (known.flyout or select(2, shapeshiftForms())[name]) then
					at = "the game's stance/form bar (where the player changes it is in their profile)"
				end
				rows[#rows + 1] = ("%s: %s%s"):format(name, at or "NOT REACHABLE",
					#variants > 1 and ("  [" .. table.concat(variants, "; ") .. "]") or "")
				if not at then
					missing[#missing + 1] = name
				end
			end
		end
	end
	local list = {}
	for form in pairs(formsSeen) do list[#list + 1] = form end
	table.sort(list)
	line("-- every castable spell (passives left out) and what presses it. Spells turn")
	line("-- into other spells in a form, and the book shows only the current form's,")
	line("-- so this is the union over forms recorded so far: " .. table.concat(list, ", ")
		.. " (0 is caster); a form not listed has not been entered since this began.")
	line("-- A layout must give every line a place: a bar slot, a wheel, or a macro.")
	for _, row in ipairs(rows) do
		line(row)
	end
	line(("-- %d not reachable%s"):format(#missing,
		#missing > 0 and (": " .. table.concat(missing, ", ")) or ""))
end

-- The last export kept, marked with why (the character released, or the export
-- itself failed): never a blank one, never an old one passing as current.
local function keepLast(why)
	local kept = (WC.AgentStore.Get("context") or ""):gsub("^%-%- kept: [^\n]*\n", "")
	WC.AgentStore.Set("context", ("-- kept: the export at %s %s, so this is the one before it\n")
		:format(date("%Y-%m-%d %H:%M:%S"), why) .. kept)
	WC.AgentStore.Set("exportFailures", { "kept the last export: " .. why })
end

section("character", function(line, part)
	line(("name: %s"):format(tostring(UnitName("player"))))
	line(("level: %s"):format(tostring(UnitLevel("player"))))
	local className, _, classID = UnitClass("player")
	line(("class: %s%s"):format(tostring(className), classID and (" (" .. tostring(classID) .. ")") or ""))
	line(("race: %s"):format(tostring(UnitRace("player"))))
	line(("faction: %s"):format(tostring(UnitFactionGroup("player"))))
	local dwKnown
	if C_SpellBook and C_SpellBook.IsSpellKnown then
		dwKnown = C_SpellBook.IsSpellKnown(674)
	elseif IsSpellKnown then
		dwKnown = IsSpellKnown(674)
	end
	if dwKnown ~= nil then
		line("dual wield: " .. (dwKnown and "yes" or "no"))
	end
	if GetMoney then
		line(("copper: %s"):format(tostring(GetMoney())))
	end
	-- The facts advice rests on, so it never suggests an off-hand beside a
	-- two-hander, a pouch already worn, or a profession already known.
	part(function()
		local xp, xpMax = UnitXP("player"), UnitXPMax("player")
		local rested = GetXPExhaustion and GetXPExhaustion()
		line(("xp: %s / %s%s"):format(tostring(xp), tostring(xpMax), rested and (", rested " .. rested) or ""))
		local zone, sub = GetRealZoneText and GetRealZoneText(), GetSubZoneText and GetSubZoneText()
		line(("zone: %s%s"):format(tostring(zone), (sub and sub ~= "" and sub ~= zone) and (" / " .. sub) or ""))
		line(("hearthstone: %s"):format(tostring(GetBindLocation())))
	end)
	part(function()
		-- the character's own watch list (WowCompanion_Buffs, when installed), empty
		-- until asked for
		if not WC.BuffWatch then return end
		local watched = WC.BuffWatch.List()
		if #watched == 0 then
			line("buffs watched: none (set with WowCompanion_WatchBuffs when the player asks)")
		else
			local missing = WC.BuffWatch.Missing()
			line(("buffs watched: %s; missing: %s"):format(table.concat(watched, ", "),
				#missing > 0 and table.concat(missing, ", ") or "none"))
		end
	end)
end)

section("equipped", function(line, part)
	line("-- inventory slot: item. A two-hand weapon in 16 means 17 cannot hold anything")
	part(function()
		local SLOTS = { [1] = "head", [2] = "neck", [3] = "shoulder", [4] = "shirt", [5] = "chest",
			[6] = "waist", [7] = "legs", [8] = "feet", [9] = "wrist", [10] = "hands", [11] = "finger1",
			[12] = "finger2", [13] = "trinket1", [14] = "trinket2", [15] = "back", [16] = "main hand",
			[17] = "off hand", [18] = "ranged", [19] = "tabard" }
		for slot = 1, 19 do
			local link = GetInventoryItemLink("player", slot)
			local text = "empty"
			if link then
				local name, _, quality, ilvl, _, _, _, _, equipLoc = C_Item.GetItemInfo(link)
				local id = C_Item.GetItemInfoInstant(link)
				text = ("%s (%s) ilvl %s%s"):format(name or link:match("%[(.-)%]") or "?", tostring(id),
					tostring(ilvl), equipLoc == "INVTYPE_2HWEAPON" and ", TWO-HAND" or "")
				local itemStr = link:match("|H(item:[^|]+)|h") or link:match("^(item:.+)$")
				if itemStr then
					local parts, variant = {}, false
					for p in (itemStr .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = p end
					for _, idx in ipairs({ 3, 4, 5, 6, 7, 8, 12, 14 }) do
						local n = tonumber(parts[idx])
						if n and n ~= 0 then variant = true break end
					end
					if variant then text = text .. ", link " .. itemStr end
				end
				local cur, max = GetInventoryItemDurability(slot)
				if cur and max and max > 0 then text = text .. (", durability %d/%d"):format(cur, max) end
			end
			line(("%2d %s: %s"):format(slot, SLOTS[slot], text))
		end
	end)
end)

section("bags", function(line, part)
	line("-- bag: name, slots, free. Bag 0 is the backpack; a bag item inside a bag is a spare")
	part(function()
		for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
			local slots = C_Container.GetContainerNumSlots(bag) or 0
			if bag == 0 and slots == 0 then
				error({ released = "the backpack reports no slots" })
			end
			local free = C_Container.GetContainerNumFreeSlots(bag) or 0
			local name = C_Container.GetBagName(bag)
			line(("%d: %s, %d slots, %d free"):format(bag, slots > 0 and (name or "?") or "EMPTY BAG SLOT", slots, free))
		end
	end)
end)

section("bag contents", bagLines)

section("skills", function(line, part)
	line("-- professions and secondary skills, rank / max")
	part(function()
		local rows, complete = WC.Professions()
		local any = false
		for _, p in ipairs(rows) do
			any = true
			line(("%s%s %s/%s"):format(p.name, p.line and (" (" .. tostring(p.line) .. ")") or "",
				tostring(p.rank), tostring(p.max)))
		end
		if not any and C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo then
			complete = true
			for i = 1, C_SkillInfo.GetNumSkillLines() or 0 do
				local info = C_SkillInfo.GetSkillLineInfo(i)
				if info and not info.isHeader and info.name then
					any = true
					local lid = info.skillLineID
					if type(info.rank) ~= "number" or type(info.maxRank) ~= "number" or not lid then
						complete = false
					end
					line(("%s%s %s/%s"):format(info.name, lid and (" (" .. tostring(lid) .. ")") or "",
						tostring(info.rank), tostring(info.maxRank)))
				end
			end
		end
		if not complete then
			line("-- incomplete: some skills were not read")
		elseif not any then
			line("-- none read: ask with a lua step before claiming they lack one")
		end
	end)
end)

section("quest log", function(line, part)
	line("-- id: title [level] (done), then objectives")
	part(function()
		for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
			local info = C_QuestLog.GetInfo(i)
			if info and not info.isHeader and info.questID then
				local done = C_QuestLog.IsComplete(info.questID)
				line(("%d: %s [%s]%s"):format(info.questID, tostring(info.title), tostring(info.level),
					done and " (done: turn it in)" or ""))
				if not done then
					for _, o in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
						if o.text and not o.finished then line("    " .. o.text) end
					end
				end
			end
		end
	end)
end)

section("action slots", function(line)
	line("-- slot: what it holds as a bar step's holds names it (a spell by its base spell, a")
	line("-- macro by its name), then names, a form's version and the game's subtype; empty")
	line("-- slots omitted. 'on screen' names the bar that draws it now; anything without it")
	line("-- is stored but not shown")
	if HasAction and GetActionInfo then
		local frames = actionFrames()
		local filled = 0
		for slot = 1, LAST_ACTION_SLOT do
			if slotHas(slot) then
				filled = filled + 1
				local what = chords.slotText(slot)
				local drawn = frames[slot]
				if drawn and drawn.visible then
					what = what .. " -- on screen: " .. tostring(drawn.label)
					local chord = chordFor(drawn.label)
					if chord then
						what = what .. " (" .. chord .. ")"
					end
				end
				line(("%3d: %s"):format(slot, what))
			end
		end
		line(("-- %d filled"):format(filled))

		line("-- empty slots on screen: where a new action can go and be seen")
		local open = {}
		for slot = 1, LAST_ACTION_SLOT do
			local drawn = frames[slot]
			if drawn and drawn.visible and not slotHas(slot) then
				local chord = chordFor(drawn.label)
				open[#open + 1] = ("%d (%s%s)"):format(slot, tostring(drawn.label),
					chord and (", " .. chord) or "")
			end
		end
		line(#open > 0 and table.concat(open, ", ") or "none")

		line("-- the controller: the chord for each bar, fixed by the game. Buttons 1-4 are")
		line("-- the d-pad left, up, right, down; 5-8 the face buttons square, triangle,")
		line("-- circle, cross (X, Y, B, A on an Xbox pad)")
		for _, bar in ipairs(chords.BARS) do
			if bar.name ~= "StanceBar" then
				line(("%s: %s"):format(bar.name, bar.held == "" and "no modifier" or bar.held))
			end
		end
		local stands, page = chords.formOf()
		line(("StanceBar: %s (GamepadStanceBarOverride %s)"):format(stands
			and ("the in-form page of %s%s, so %s in a form or stance"):format(stands,
				page > 1 and (" page " .. page) or "", barModifier(stands) == "" and "no modifier" or barModifier(stands))
			or "stands in for no bar", tostring(C_CVar.GetCVar("GamepadStanceBarOverride"))))
		local formNames = shapeshiftForms()
		if #formNames > 0 then
			local form = GetShapeshiftForm and GetShapeshiftForm() or 0
			line(("forms/stances: %s; in: %s"):format(table.concat(formNames, ", "),
				form == 0 and "none" or (formNames[form] or tostring(form))))
			line("-- changing form or stance: where the player does it is in their profile, never assumed")
		end
	else
		line("-- HasAction/GetActionInfo unavailable")
	end
end)

section("macros", function(line)
	if GetNumMacros and GetMacroInfo then
		local global, perChar = GetNumMacros()
		line(("-- %s global, %s character"):format(tostring(global), tostring(perChar)))
		for index = 1, 200 do
			local name, _, body = GetMacroInfo(index)
			if name then
				line(("%d: %s"):format(index, name))
				local shown = (tostring(body or "")):gsub(newline, newline .. "    ")
				line("    " .. shown)
			end
		end
	else
		line("-- GetNumMacros/GetMacroInfo unavailable")
	end
end)

section("spellbook", function(line)
	line("-- also the vocabulary the transcriber needs: these are the words you will say")
	-- C_SpellBook only: this build has no GetNumSpellTabs or GetSpellTabInfo
	-- (docs/api-1.60.1.txt). A skill line the count promised but the game
	-- gives no info for means it has released the character (a quit); say
	-- so instead of writing nothing.
	local bank = Enum.SpellBookSpellBank.Player
	for tab = 1, C_SpellBook.GetNumSpellBookSkillLines() do
		local info = C_SpellBook.GetSpellBookSkillLineInfo(tab)
		if not info then
			error({ released = ("skill line %d of %d gave no info")
				:format(tab, C_SpellBook.GetNumSpellBookSkillLines()) })
		end
		line("-- " .. tostring(info.name))
		for at = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
			local item = C_SpellBook.GetSpellBookItemInfo(at, bank)
			if item and item.name then
				line(("%s %s (%s)"):format(tostring(item.itemType), item.name, tostring(item.spellID)))
			end
		end
	end
end)

section("reach", function(line)
	reachLines(line, actionFrames())
end)

section("modules", function(line)
	line("-- Lua the agent stored; each runs at every login: player/modules/<Name>.lua")
	local all = effectiveModules()
	local stored = {}
	for name in pairs(all) do
		stored[#stored + 1] = name
	end
	table.sort(stored)
	for _, name in ipairs(stored) do
		local _, lines = tostring(all[name].code):gsub(newline, "")
		line(("%s: player/modules/%s.lua (%d lines)"):format(name, name, lines))
	end
	if #stored == 0 then
		line("none")
	end
end)

section("capabilities", function(line)
	line("-- what other addons (and the game alone) provide, best first: call")
	line("-- WC.Use(name).method(...), never an integration directly (Engine.lua)")
	local caps = WC.Capabilities and WC.Capabilities() or {}
	if #caps == 0 then
		line("none")
	else
		for _, cap in ipairs(caps) do
			line(("%s: %s"):format(cap.name, #cap.using > 0 and table.concat(cap.using, ", ") or "nothing loaded"))
		end
	end
	-- providers whose self-check failed: the other addon changed; repair the provider
	for _, p in ipairs(WC.ProviderProblems and WC.ProviderProblems() or {}) do
		line(("BROKEN %s provider %s: %s (fix Providers/)"):format(p.cap, p.provider, p.why))
	end
end)

section("steps run", function(line)
	line("-- the last steps the game ran for you (agent code, bar and macro steps), this")
	line("-- session and before, oldest first")
	local runs = WC.Sandbox and WC.Sandbox.Runs and WC.Sandbox.Runs() or {}
	for at = math.max(1, #runs - 9), #runs do
		local run = runs[at]
		line(("%s %s: %s"):format(date("%H:%M:%S", run.at or 0), tostring(run.label),
			tostring(run.outcome)))
		if run.printed and run.printed ~= "" then
			line("    " .. (run.printed:gsub(newline, newline .. "    ")))
		end
	end
	if #runs == 0 then
		line("none")
	end
end)

-- Lua errors are not here: the PC reads them live from the game's own log
-- (src/context.rs, Logs/General.log), where Blizzard writes every one
section("blocked", function(line)
	local blocked = WC.AgentStore.Blocked()
	line("-- actions the game blocked (\"Interface action failed\"), newest first")
	for at = #blocked, math.max(1, #blocked - 9), -1 do
		local b = blocked[at]
		line(("%s x%d: %s %s%s"):format(date("%m-%d %H:%M:%S", b.at or 0), b.count or 1, tostring(b.event), tostring(b.what), b.combat and " (in combat)" or ""))
	end
	if #blocked == 0 then line("none") end
	-- the notices with no ADDON_ACTION_BLOCKED (SmartNavigation's wrapped calls),
	-- each with our calling line (Sandbox.lua's hook)
	local notices = WC.Sandbox and WC.Sandbox.BlockedNotices and WC.Sandbox.BlockedNotices() or {}
	for at = #notices, math.max(1, #notices - 9), -1 do
		line("notice " .. tostring(notices[at]))
	end
	local taint = WC.Sandbox and WC.Sandbox.BlockedTaint and WC.Sandbox.BlockedTaint()
	if taint then
		line("controller cursor taint at the first failure: " .. taint)
	end
	local audit = WowCompanion_TaintAudit and WowCompanion_TaintAudit.BlockedAudit and WowCompanion_TaintAudit.BlockedAudit()
	if audit then line(audit) end
end)

-- The given sections' lines, each under its heading and a line saying when it was
-- read and what reads it again now. Every section, and every part of one, runs
-- through part(): a failure is written where the data would have been and returned
-- in failures, never swallowed. A reader that gets nothing where the game must
-- answer raises, rather than writing that nothing as data. A reader that proves the
-- game has let go of the character (at a quit the export runs after it has:
-- equipped, money and bars all read empty) raises { released = why }, returned as
-- released.
local function write(list, stamp)
	local out, failures, current, released = {}, {}, nil, nil
	local function line(text) out[#out + 1] = text end
	local function part(fn, ...)
		local ok, why = pcall(fn, ...)
		if not ok then
			if type(why) == "table" and why.released then
				released = released or (current .. ": " .. why.released)
				why = why.released
			end
			why = tostring(why)
			line("-- FAILED, this part is missing: " .. why)
			failures[#failures + 1] = current .. ": " .. why
		end
		return ok
	end
	for _, s in ipairs(list) do
		current = s.name
		if #out > 0 then line("") end
		line("== " .. s.name .. " ==")
		line(("-- read %s; as it is now: WowCompanion_ExportText(%q)"):format(stamp, s.name))
		part(s.fn, line, part)
	end
	return out, failures, released
end

-- One section as it is now, as the export writes it (a live read for the strip:
-- WowCompanion_Strip.Send(WowCompanion_ExportText("action slots")))
function WowCompanion_ExportText(name)
	local names = {}
	for _, s in ipairs(sections) do
		if s.name == name then return table.concat((write({ s }, date("%Y-%m-%d %H:%M:%S"))), newline) end
		names[#names + 1] = ("%q"):format(s.name)
	end
	return ("no section %q; the sections: %s"):format(tostring(name), table.concat(names, ", "))
end

-- The export, its failures kept in exportFailures (the Settings' Status shows
-- them); for a released character, the last one written while it was there, marked,
-- instead of a blank one
local function exportContext()
	local version, build = GetBuildInfo()
	local stamp = date("%Y-%m-%d %H:%M:%S")
	local out, failures, released = write(sections, stamp)
	table.insert(out, 1, ("-- WowCompanion context, %s, client %s build %s")
		:format(stamp, tostring(version), tostring(build)))
	table.insert(out, 2, "")
	if released and WC.AgentStore.Get("context") then
		keepLast("found the character released (" .. released .. ")")
		return #out
	end
	WC.AgentStore.Set("exportFailures", #failures > 0 and failures or nil)
	WC.AgentStore.Set("context", table.concat(out, newline) .. newline)
	return #out
end

WC.Export = {
	-- the export written to the save; one that fails keeps the last, marked, and
	-- goes to the game's error handler
	Context = function()
		local ok, lines = pcall(exportContext)
		if ok then return lines end
		keepLast("failed (" .. tostring(lines) .. ")")
		geterrorhandler()("the export: " .. tostring(lines))
		return 0
	end,
	Failures = function() return WC.AgentStore.Get("exportFailures") end,
	NoteForms = noteForms,
	-- an addon's own section, fn(line, part), written after the Agent's in the order added
	Section = section,
}

-- The Lua errors the game holds now, newest last, for a strip read: the game's
-- Logs\General.log (the export's `lua errors`) is written late, so an error the
-- player sees may not be there yet. Blizzard's error window keeps every one
-- (ScriptErrorsFrame.errorData, read only), shown or not.
function WowCompanion_ErrorsText(n)
	local data = ScriptErrorsFrame and ScriptErrorsFrame.errorData or {}
	local out = { ("%d errors this session"):format(#data) }
	for i = math.max(1, #data - (n or 5) + 1), #data do
		local e = data[i]
		out[#out + 1] = ("-- %d x%s: %s\n%s"):format(i, tostring(e.count), tostring(e.message), tostring(e.stack or ""):sub(1, 900))
	end
	return table.concat(out, "\n")
end
