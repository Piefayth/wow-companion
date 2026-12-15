-- What the bars and the extra buttons share: the settings, the after-combat queue,
-- a notice, the eight keys of a gamepad bar, and the press look.
local _, CB = ...

-- Each bar's buttons in Blizzard's order: d-pad left, up, right, down; square,
-- triangle, circle, cross.
CB.KEYS = SimpleController.KEYS
CB.PRESS_DROP = 2 -- Blizzard's PUSHED_BUTTON_ANCHOR_OFFSET; its addon may load after this one
CB.HOLD_TIME = 86400
CB.PROMPT_Y = -35 -- where Blizzard's XML puts each bar's trigger prompt

function CB.KeysText(keys, sep)
	local names = {}
	for i, key in ipairs(keys) do names[i] = GetBindingText(key) end
	return table.concat(names, sep or " + ")
end

-- Whether a source's eight slots hold nothing.
function CB.IsEmpty(source)
	for slot = source.first, source.first + 7 do
		if HasAction(slot) then return false end
	end
	return true
end

-- Blizzard's controller interface is on: everything here is built on its bars.
function CB.ControllerMode()
	return C_InputInterfaceStyle.GetCurrentStyle() == Enum.InputDeviceInterfaceType.Gamepad
end

-- Whether Blizzard's prompts have a picture for a key: the standard controller
-- buttons do; a paddle or a keyboard key does not, and a prompt given one fails.
function CB.HasPicture(key)
	local ok, textures = pcall(InputIconTextureSetUtility.GetActiveInputIconButtonTextures, key)
	return ok and textures ~= nil
end

-- A binding's name as Blizzard's Keybindings screen shows it.
function CB.BindingName(action)
	return _G["BINDING_NAME_" .. action] or action
end

local placed, paged
function CB.Placed(row) return placed and placed[row] end
function CB.Paged() return paged or {} end

-- Whether `key` starts one of the bars on (Bars.lua binds it): it does nothing else,
-- the extra buttons included.
function CB.IsStarter(key)
	for _, row in ipairs(CB.Bars()) do
		if placed[row] and tContains(row.keys, key) and CB.IsStarterKey(key) then return true end
	end
	return false
end

-- A chord as the player reads it: its buttons, "+" between them in any order, "then"
-- in an order.
function CB.ChordName(keys, order) return CB.KeysText(keys, order == "any" and " + " or " then ") end

-- A row by name: a bar and its chord, or the extra buttons.
function CB.RowName(row)
	if row == CB.EXTRAS then return "Extra buttons" end
	return row.name .. (row.keys and ": " .. CB.ChordName(row.keys, row.order) or "")
end

local afterCombat = {}
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_LOGIN")
local atLogin = {}
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		SimpleControllerBarsDB = SimpleControllerBarsDB or {}
		local db = SimpleControllerBarsDB
		for _, row in ipairs(CB.Bars()) do
			row.keys = CB.Enabled(db, row) and CB.ChordKeys(db[row.setting]) or nil
			row.order = db[row.setting .. "Order"] or "any"
			row.flyout = row.keys and CB.Flyout(row.keys)
		end
		-- where each row keeps its spells, laid out once per load (CB.Layout)
		placed, paged = CB.Layout(SimpleControllerBarsDB, CB.IsEmpty)
		for _, fn in ipairs(atLogin) do fn() end
		return
	end
	local queued = afterCombat
	afterCombat = {}
	for _, fn in ipairs(queued) do fn() end
end)

function CB.AtLogin(fn) atLogin[#atLogin + 1] = fn end

function CB.AfterCombat(fn)
	if InCombatLockdown() then afterCombat[#afterCombat + 1] = fn else fn() end
end

function CB.Say(text) SimpleController.Say(text, "Bars") end

-- A press looks like Blizzard's: the button drops by PRESS_DROP under its pushed
-- art, done from secure code so it works in a fight. A watch holds `center` (a
-- protected point on the bar) and `button<i>`/`cover<i>` for each button.
CB.PRESS = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if cover:IsShown() then return end
	cover:Show()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y - %d)
]]):format(CB.PRESS_DROP)

CB.RELEASE = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if not cover:IsShown() then return end
	cover:Hide()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y + %d)
]]):format(CB.PRESS_DROP)

-- Blizzard's pushed art over a button, shown by the secure press.
function CB.Cover(shown)
	local cover = CreateFrame("Frame", nil, shown, "SecureHandlerBaseTemplate")
	cover:SetFrameLevel(shown:GetFrameLevel() + 5)
	cover:SetAllPoints()
	local art = cover:CreateTexture(nil, "OVERLAY")
	art:SetAllPoints()
	art:SetAtlas(shown.PushedTexture:GetAtlas())
	cover:Hide()
	return cover
end

-- A watch for the press look on `bar`. Secure code may anchor only to an explicitly
-- protected frame, and the bar is protected only through its buttons: `center`
-- marks the bar's centre.
function CB.Watch(name, parent, bar)
	local watch = CreateFrame("Frame", name, parent, "SecureHandlerBaseTemplate")
	watch:SetSize(1, 1)
	watch:SetPoint("CENTER")
	local center = CreateFrame("Frame", nil, bar, "SecureHandlerBaseTemplate")
	center:SetSize(1, 1)
	center:SetPoint("CENTER")
	watch:SetFrameRef("center", center)
	watch:SetAttribute("cb-press", CB.PRESS)
	watch:SetAttribute("cb-release", CB.RELEASE)
	return watch, center
end

-- A frame of ours visible exactly while one of Blizzard's is: our bars and labels
-- live in it, never inside Blizzard's frames. It is never shown or hidden for them,
-- only made transparent: a frame shown or hidden in the middle of Blizzard's own work
-- runs our buttons' show and hide there (its action button template's, reading values
-- our code wrote), and Blizzard's work then runs tainted. Measured twice: our bars
-- inside the bind screen, then a mirror that showed and hid this box from Blizzard's
-- show and hide; both had entering Edit Action Bar refused its focus call (taint.log,
-- 2026-11-23). The alpha is set by a secure snippet on a bare frame inside Blizzard's,
-- as the chords' watchers are: no addon Lua runs there, and it works in a fight.
-- In the editor, one strata up (that of its own dialogs): its frame darkens the screen
-- with a texture of its own and rises to the top of its strata as it opens (toplevel),
-- over any box of ours there; its bars are inside it, so above. Blizzard's templates
-- fix their own strata (its bar's is LOW), so every frame put in a box of ours takes
-- the box's (CB.InBox): one left at LOW in Simple Controller's editor sat under its
-- shade, greyed, its prompts hidden (the extra buttons, 2026-11-24).
local mirrors = {}
function CB.InBox(frame, box)
	frame:SetFrameStrata(box:GetFrameStrata())
	return frame
end
function CB.Mirror(blizzard)
	if mirrors[blizzard] then return mirrors[blizzard] end
	local box = CreateFrame("Frame", nil, UIParent, "SecureHandlerBaseTemplate")
	local editor = GamepadActionBarEditFrame
	box:SetFrameStrata(editor ~= nil and blizzard == editor.PageUnit and "DIALOG" or blizzard:GetFrameStrata())
	box:SetFrameLevel(blizzard:GetFrameLevel() + 10)
	box:SetSize(1, 1)
	box:SetPoint("CENTER")
	box:SetAlpha(blizzard:IsVisible() and 1 or 0)
	local proxy = CreateFrame("Frame", nil, blizzard, "SecureHandlerBaseTemplate")
	proxy:SetFrameRef("box", box)
	SecureHandlerWrapScript(proxy, "OnShow", proxy, [[ self:GetFrameRef("box"):SetAlpha(1) ]])
	SecureHandlerWrapScript(proxy, "OnHide", proxy, [[ self:GetFrameRef("box"):SetAlpha(0) ]])
	mirrors[blizzard] = box
	return box
end

-- The buttons to hold, under a bar of ours, in the bar's mirror box.
function CB.Prompt(keys, under, box)
	local prompt = CB.InBox(SimpleController.Prompt(box, keys), box)
	prompt:SetPoint("CENTER", under, "CENTER", 0, CB.PROMPT_Y)
	-- drawn over the bar's buttons, never under them
	prompt:SetFrameLevel(under:GetFrameLevel() + 10)
	return prompt
end

-- A row's own offset from where it is put (the Layout page's sliders), per character.
function CB.Offset(row)
	local db = SimpleControllerBarsDB
	return db[row.setting .. "X"] or 0, db[row.setting .. "Y"] or 0
end

-- Blizzard's own settings of its controller bars (Edit Mode), as its bars read them.
local function main() return GamepadMainActionBarFrame end
local function promptsOn() return main() ~= nil and main().showButtonIcons == true end
function CB.Highlight() return main() ~= nil and main().showHighlight == true end
function CB.Compact() return main() ~= nil and main().useCompactLayout == true end

-- Whether each button shows its key ("Show Button Prompts"), for our bars' buttons, the
-- extra buttons and Blizzard's alike: off, unless the bars must hear the triggers through
-- Blizzard's prompts (CB.Reconcile), which are then on under a fade (db.hidePrompts).
function CB.PromptsHidden() return SimpleControllerBarsDB.hidePrompts == true end
function CB.SetPromptsHidden(hide) SimpleControllerBarsDB.hidePrompts = hide and true or nil end
function CB.ButtonPrompts() return promptsOn() and not CB.PromptsHidden() end
function CB.ButtonIcons(bar)
	if CB.ButtonPrompts() then bar:ShowButtonIcons() else bar:HideButtonIcons() end
end

-- How the bars hear presses (Keys.lua's Step): every one with Blizzard's prompts shown
-- (each press moves them), shoulders after a trigger unheard in Compact, triggers unheard
-- with neither. `compact` asks what it will be, once reconciled.
function CB.Mode() return CB.Compact() and "c" or promptsOn() and "a" or "q" end
function CB.ModeWith(compact) return compact and "c" or "a" end

-- Changes Blizzard's settings of its controller bars ({[setting] = true or false},
-- Enum.EditModeGamepadMainActionBarSetting) in the layout in use, as its Edit Mode
-- saves them; a preset layout, which cannot change, is first copied to an account
-- layout of ours, made the one in use. Why not, or nil.
local LAYOUT = "Simple Controller"
function CB.SetEditMode(changes)
	if InCombatLockdown() then return "Blizzard's settings change out of combat." end
	if EditModeManagerFrame:IsEditModeActive() then return "Close Edit Mode first." end
	local info = C_EditMode.GetLayouts()
	local presets = EditModePresetLayoutManager:GetCopyOfPresetLayouts()
	local preset = presets[info.activeLayout]
	local layout = preset or info.layouts[info.activeLayout - #presets]
	if not layout then return end
	-- A save itself notifies us. Only a changed persisted setting merits a write,
	-- not the hidden frame's default value or a system absent in this layout.
	local changed = false
	for _, system in ipairs(layout.systems) do
		if system.system == Enum.EditModeSystem.GamepadMainActionBar then
			for _, each in ipairs(system.settings) do
				local requested = changes[each.setting]
				local value = requested and 1 or 0
				if requested ~= nil and value ~= each.value then each.value, changed = value, true end
			end
		end
	end
	if not changed then return end
	if not preset then
		C_EditMode.SaveLayouts(info)
		C_EditMode.SetActiveLayout(info.activeLayout)
		return
	end
	local accounts, at = 0, 1
	for i, layout in ipairs(info.layouts) do
		if layout.layoutType == Enum.EditModeLayoutType.Account then accounts, at = accounts + 1, i + 1 end
	end
	if accounts >= Constants.EditModeConsts.EditModeMaxLayoutsPerType then
		return "Edit Mode has no room for a layout of ours: delete one there."
	end
	layout.layoutType, layout.layoutName = Enum.EditModeLayoutType.Account, LAYOUT
	table.insert(info.layouts, at, layout)
	C_EditMode.SaveLayouts(info)
	C_EditMode.OnLayoutAdded(#presets + at, true, false)
	CB.Say(("Your Edit Mode layout was a preset, which cannot change: it is now a copy, %q."):format(LAYOUT))
end

-- Whether the bars hear the triggers only through Blizzard's prompts: a bar is on, and
-- Compact off.
function CB.NeedsPrompts()
	if CB.Compact() then return false end
	for _, row in ipairs(CB.Bars()) do
		if placed[row] then return true end
	end
	return false
end

-- Blizzard's prompts on while the bars need them, faded out if the player has them off;
-- off again once not needed, as the player had them.
function CB.Reconcile()
	if not CB.ControllerMode() or not placed or EditModeManagerFrame:IsEditModeActive() then return end
	local problem
	if CB.NeedsPrompts() and not promptsOn() then
		CB.SetPromptsHidden(true)
		problem = CB.SetEditMode({ [Enum.EditModeGamepadMainActionBarSetting.ShowButtonPrompts] = true })
	elseif not CB.NeedsPrompts() and CB.PromptsHidden() then
		CB.SetPromptsHidden(false)
		if promptsOn() then problem = CB.SetEditMode({ [Enum.EditModeGamepadMainActionBarSetting.ShowButtonPrompts] = false }) end
	end
	if problem then CB.Say("The bars hear the triggers only with Show Input Prompts on: " .. problem) end
end

-- Blizzard's layouts applied (at login too): the prompts reconciled, then each part
-- told. A frame later, outside Blizzard's own handling of it, which a change of ours
-- would run inside of.
local editModeChanged = {}
function CB.OnEditMode(fn) editModeChanged[#editModeChanged + 1] = fn end
local editMode = CreateFrame("Frame")
editMode:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
editMode:SetScript("OnEvent", function()
	C_Timer.After(0, function()
		CB.AfterCombat(function()
			CB.Reconcile()
			for _, fn in ipairs(editModeChanged) do fn() end
		end)
	end)
end)

-- Laying out again after a Layout change: each part adds its own.
local relayouts = {}
function CB.OnRelayout(fn) relayouts[#relayouts + 1] = fn end
function CB.Relayout()
	CB.AfterCombat(function() for _, fn in ipairs(relayouts) do fn() end end)
end

-- Sized and placed against the bottom bar, as Blizzard's own bars are, then moved
-- by the row's own offset.
function CB.Put(bars, bar, x, y, row)
	if row then
		local dx, dy = CB.Offset(row)
		x, y = x + dx, y + dy
	end
	local bottom = bars.bottomBar
	local scale = bottom:GetEffectiveScale()
	bar:SetScale(scale / bar:GetParent():GetEffectiveScale())
	bar:ClearAllPoints()
	bar:SetPoint("CENTER", bottom, "CENTER", x, y)
end
