-- WowCompanion_Agent: name lookups and which chord fires which bar button, as
-- WC.Chords. The pad itself is read by WowCompanion_Link (Pad.lua, WC.Pad).

-- Name lookups, asked rather than assumed: C_Spell and C_Item answer by ID, and
-- a call that errors or returns nothing reads as unknown.
local function spellName(id)
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, id)
		if ok and type(info) == "table" and info.name then
			return info.name
		end
	end
	return nil
end

local function itemName(id)
	if C_Item and C_Item.GetItemInfo then
		local ok, name = pcall(C_Item.GetItemInfo, id)
		if ok and type(name) == "string" then
			return name
		end
	end
	return nil
end

-- The action slot space is not 1..120 on this client. The classic bars use the
-- low numbers, but the gamepad UI draws 181..272 (top 181-184, left 185-192, right
-- 193-200, bottom 201-208, stance 265-272) and the extra action button sits at 397.
-- Measured from the live UI. Scan well past that; an invalid slot just errors.
local LAST_ACTION_SLOT = 1024

local function slotHas(slot)
	local ok, has = pcall(HasAction, slot)
	return ok and has
end

-- A spell's base spell: the one a form's version stands in for, the same in every form
local function baseSpell(id)
	if not (C_SpellBook and C_SpellBook.FindBaseSpellByID) then return id end
	local ok, base = pcall(C_SpellBook.FindBaseSpellByID, id)
	return ok and base or id
end

-- What a slot holds, by what stays the same while it stays on the slot: a spell by its
-- base spell ("spell 5179"; the ID the slot shows changes with a form), a macro by its
-- name ("macro Forms"; the ID the slot gives is its shown spell's, which changes with
-- its conditions), anything else by its kind and ID ("item 159"); "empty"; "unknown"
-- for a slot the game says is filled and gives nothing for. A bar step's `holds` is
-- compared with this.
local function slotHolds(slot)
	if not slotHas(slot) then return "empty" end
	local ok, kind, id = pcall(GetActionInfo, slot)
	if not (ok and kind) then return "unknown" end
	if kind == "spell" then return "spell " .. tostring(baseSpell(id)) end
	if kind == "macro" then return "macro " .. tostring(GetActionText(slot) or "?") end
	return ("%s %s"):format(tostring(kind), tostring(id))
end

-- slotHolds with names and the game's subtype: "spell 5179 (Wrath) [spell]", a form's
-- version as "now <id> (<name>)", "macro Forms [spell]", "item 159 (Water)"; the
-- action slots section's line and a bar step's report alike
local function slotText(slot)
	local holds = slotHolds(slot)
	if holds == "empty" or holds == "unknown" then return holds end
	local kind, id, subType = GetActionInfo(slot)
	local named = ""
	if kind == "spell" then
		local base = baseSpell(id)
		named = " (" .. tostring(spellName(base) or "?") .. ")"
		if base ~= id then named = named .. (", now %s (%s)"):format(tostring(id), tostring(spellName(id) or "?")) end
	elseif kind == "item" then
		named = " (" .. tostring(itemName(id) or "?") .. ")"
	end
	return holds .. named .. ((subType and subType ~= "") and (" [" .. tostring(subType) .. "]") or "")
end

-- "GamepadMainActionBarFramePageUnitLeftCenteredAnchorLeftBarActionButton3" -> "LeftBar 3"
local function barLabel(name)
	return (tostring(name):gsub("^GamepadMainActionBarFramePageUnit", "")
		:gsub("^%a-CenteredAnchor", ""):gsub("ActionButton(%d+)$", " %1"))
end

-- Which chord fires which button is fixed by the game's gamepad bars: each bar's
-- triggers held, its buttons in order d-pad left, up, right, down, then the face
-- buttons. The in-form page (StanceBar) stands in for the bar its setting names,
-- GamepadStanceBarOverride (Enum.GamepadStanceBarOverride: 1 none; 2-4 page 1's
-- left, right, bottom; 5-8 page 2's top, left, right, bottom; 9-12 page 3's).
local BARS = {
	{ name = "TopBar", held = "" },
	{ name = "LeftBar", held = "L2" },
	{ name = "RightBar", held = "R2" },
	{ name = "BottomBar", held = "L2+R2" },
	{ name = "StanceBar" },
}
local BUTTON_WORDS = { "left", "up", "right", "down", "square", "triangle", "circle", "cross" }
local OVERRIDE_BARS = { "LeftBar", "RightBar", "BottomBar", "TopBar" }

-- the bar name and page the in-form page stands in for, or nil for none
local function formOf()
	local value = tonumber(C_CVar.GetCVar("GamepadStanceBarOverride"))
	if not value or value < 2 then
		return nil
	end
	return OVERRIDE_BARS[(value - 2) % 4 + 1], math.floor((value - 2) / 4) + 1
end

-- "L2+R2" for a bar's name, "" for the top bar's; the in-form page's is the one
-- of the bar it stands in for, nil when it stands in for none
local function barModifier(name)
	if name == "StanceBar" then
		name = formOf()
	end
	for _, bar in ipairs(BARS) do
		if bar.name == name then
			return bar.held
		end
	end
	return nil
end

-- "L2+R2 + right" for a label like "BottomBar 3", nil off the gamepad bars
local function chordFor(label)
	local name, index = tostring(label):match("^(.-) (%d+)$")
	local modifier, button = barModifier(name), BUTTON_WORDS[tonumber(index)]
	if not (modifier and button) then
		return nil
	end
	return modifier == "" and button or (modifier .. " + " .. button)
end

-- slot -> { visible = bool, label = "LeftBar 3" } for every slot some frame draws.
-- The label is the first visible frame's, since several frames (edit mode, the
-- hidden classic bars) can point at the same slot.
local function actionFrames()
	local slots = {}
	if not EnumerateFrames then
		return slots
	end
	local frame, walked = EnumerateFrames(), 0
	while frame and walked < 50000 do
		walked = walked + 1
		local slot = type(frame.action) == "number" and frame.action or nil
		if not slot and frame.GetAttribute then
			local ok, value = pcall(frame.GetAttribute, frame, "action")
			if ok and type(value) == "number" then
				slot = value
			end
		end
		if slot and slot > 0 then
			local entry = slots[slot] or { visible = false }
			local shown = frame.IsVisible and frame:IsVisible() or false
			if shown and not entry.visible then
				entry.label = barLabel(frame.GetName and frame:GetName())
			end
			entry.visible = entry.visible or shown
			slots[slot] = entry
		end
		frame = EnumerateFrames(frame)
	end
	return slots
end

-- Every spell the player can cast, and where each one can be pressed.
--
-- The spellbook lists what it shows in the form you are in, and a form can turn
-- an entry into a different spell. So each walk records what every entry turns
-- into in the current form (its override, and the name the book shows); the
-- export keeps the union across this character's forms, refreshed whenever the
-- form changes. A flyout is opened up into its spells. The reach section then
-- checks each castable one against the bar pages, wheels and macros, so a spell
-- nothing can press is listed by name instead of quietly missing.
local function bookEntries()
	local found = {}
	if not (C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines) then
		return found
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
	local flyoutType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Flyout
	for tab = 1, C_SpellBook.GetNumSpellBookSkillLines() do
		local info = C_SpellBook.GetSpellBookSkillLineInfo(tab)
		local offset = info and info.itemIndexOffset or 0
		for at = offset + 1, offset + (info and info.numSpellBookItems or 0) do
			local item = C_SpellBook.GetSpellBookItemInfo(at, bank)
			if item and item.name then
				if flyoutType and item.itemType == flyoutType and GetFlyoutInfo and GetFlyoutSlotInfo then
					-- called the way Blizzard's SpellFlyout.lua calls them
					local _, _, numSlots = GetFlyoutInfo(item.actionID)
					for i = 1, numSlots or 0 do
						local spellID, overrideID, known, name = GetFlyoutSlotInfo(item.actionID, i)
						if spellID and known then
							found[#found + 1] = { id = spellID, override = overrideID,
								name = name or spellName(spellID), flyout = item.name }
						end
					end
				elseif item.spellID then
					found[#found + 1] = { id = item.spellID, name = item.name, passive = item.isPassive or nil }
				end
			end
		end
	end
	return found
end

WC.Chords = {
	BARS = BARS,
	LAST_ACTION_SLOT = LAST_ACTION_SLOT,
	actionFrames = actionFrames,
	barModifier = barModifier,
	bookEntries = bookEntries,
	chordFor = chordFor,
	formOf = formOf,
	slotHas = slotHas,
	slotHolds = slotHolds,
	slotText = slotText,
	spellName = spellName,
}
