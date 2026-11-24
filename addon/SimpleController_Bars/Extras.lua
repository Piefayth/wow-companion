-- Extra buttons: eight entries in Blizzard's Keybindings screen ("Simple Controller"),
-- each casting its own slot: by default Action Bar 8's first eight (CB.Layout).
-- The player binds them to any key there; the binding is the one truth, and is
-- mirrored as a non-priority override, which beats the gamepad context's own hold
-- on a button (L3's auto run) in play and still loses to the menus' and to the
-- priority ones (shoulder+L3, centre camera). Each bound button shows in a row under
-- the bottom bar, with its key's prompt; unbound ones show nowhere.
-- Filled like the chord bars: in Blizzard's bind screen, press the extra's key while
-- it is binding a spell.
local _, CB = ...

local COUNT = 8
local FIRST -- the first of their slots, from the layout at login
local BELOW_BOTTOM = 72 -- clears the bottom bar's own prompt
local GAP = 8

local function command(i) return ("CLICK SimpleControllerBarsExtra%d:LeftButton"):format(i) end

for i = 1, COUNT do _G["BINDING_NAME_" .. command(i)] = ("Extra button %d"):format(i) end

-- The key bound to each extra, the first of its keys.
local function keys()
	local out = {}
	for i = 1, COUNT do out[i] = GetBindingKey(command(i)) end
	return out
end

-- A bar of the template whose eight buttons hold our slots, laid in a row.
local function buildRow(name, pageUnit)
	local bar = CreateFrame("Frame", name, pageUnit, "GamepadActionBarTemplate")
	local hidden = CreateFrame("Frame", nil, bar)
	hidden:Hide()
	for i, button in ipairs(bar.actionButtons) do
		button:SetAttribute("action", FIRST + i - 1)
		button:SetID(FIRST + i - 1)
		button:UpdateAction()
	end
	bar:CollapseActionButtons()
	bar:HideButtonIcons()
	bar:Show()
	local center = CreateFrame("Frame", nil, bar, "SecureHandlerBaseTemplate")
	center:SetSize(1, 1)
	center:SetPoint("CENTER")
	local row = { bar = bar, hidden = hidden, center = center, prompts = {} }
	for i, button in ipairs(bar.actionButtons) do
		local prompt = CreateFrame("Frame", nil, pageUnit.CenteredIcons, "InputPromptOneIconTemplate")
		prompt:SetUseDropShadow(true)
		prompt:SetPoint("CENTER", button, "CENTER", 0, CB.PROMPT_Y)
		row.prompts[i] = prompt
	end
	return row
end

-- Bound buttons in a row, centred; the rest under a hidden parent.
local function layRow(row, bound)
	local shown = {}
	for i, button in ipairs(row.bar.actionButtons) do
		if bound[i] then shown[#shown + 1] = i else button:SetParent(row.hidden) end
		row.prompts[i]:SetShown(CB.ShowPrompts() and bound[i] ~= nil and bound[i]:find("^PAD") ~= nil)
	end
	local width = row.bar.actionButtons[1]:GetWidth() + GAP
	for n, i in ipairs(shown) do
		local button = row.bar.actionButtons[i]
		button:SetParent(row.bar)
		button:ClearAllPoints()
		button:SetPoint("CENTER", row.center, "CENTER", (n - (#shown + 1) / 2) * width, 0)
		local prompt = row.prompts[i]
		if prompt:IsShown() then
			prompt:SetPromptInputIconKey(1, bound[i])
			prompt:RefreshInputPromptSize()
		end
	end
end

local function buildCasts(row, owner)
	local watch = CB.Watch(nil, row.bar, row.bar)
	for i, button in ipairs(row.bar.actionButtons) do
		watch:SetFrameRef("button" .. i, button)
		watch:SetFrameRef("cover" .. i, CB.Cover(button))
		local cast = CreateFrame("Button", "SimpleControllerBarsExtra" .. i, UIParent, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
		cast:RegisterForClicks("AnyDown", "AnyUp")
		cast:SetAttribute("useOnKeyDown", true)
		cast:SetAttribute("type", "action")
		cast:SetAttribute("action", FIRST + i - 1)
		cast:SetFrameRef("watch", watch)
		SecureHandlerWrapScript(cast, "OnClick", watch, ([[
			local watch = self:GetFrameRef("watch")
			if not down then
				watch:RunAttribute("cb-release", %d)
				return false
			end
			watch:RunAttribute("cb-press", %d)
		]]):format(i, i))
	end
	return function(bound)
		ClearOverrideBindings(owner)
		for i = 1, COUNT do
			for _, key in ipairs({ GetBindingKey(command(i)) }) do
				SetOverrideBindingClick(owner, false, key, "SimpleControllerBarsExtra" .. i, "LeftButton")
			end
		end
		layRow(row, bound)
	end
end

-- In Blizzard's bind screen: a copy of the row, and an extra's key pressed while it
-- is binding puts the spell there. Blizzard blocks some keys on that screen (L3),
-- so they are read rather than caught; a key with a modifier is not read.
local function buildBindScreen(edit)
	local unit = edit.PageUnit
	local row = buildRow("SimpleControllerBarsExtraBind", unit)
	local watched, down, placed = {}, {}, false
	CB.OnRelayout(function() placed = false end)
	local function relay(bound)
		layRow(row, bound)
		watched = bound
	end
	local reader = CreateFrame("Frame", nil, edit)
	reader:SetScript("OnShow", function()
		for i, key in pairs(watched) do down[i] = not key:find("-") and IsKeyDown(key) end
	end)
	reader:SetScript("OnUpdate", function()
		if not placed and not InCombatLockdown() and unit.actionBars.bottomBar:GetCenter() then
			CB.Put(unit.actionBars, row.bar, 0, -BELOW_BOTTOM, CB.EXTRAS)
			CB.ButtonIcons(row.bar)
			placed = true
		end
		local binding = CB.Binding(edit)
		for i, key in pairs(watched) do
			local now = not key:find("-") and IsKeyDown(key)
			if now and not down[i] and binding then CB.PlaceHeld(edit, FIRST + i - 1, GetBindingText(key)) end
			down[i] = now
		end
	end)
	return relay
end

CB.AtLogin(function()
	local pageUnit = GamepadMainActionBarFrame and GamepadMainActionBarFrame.PageUnit
	local placed = CB.Layout(SimpleControllerBarsDB, CB.IsEmpty)
	if not (CB.ControllerMode() and pageUnit and placed[CB.EXTRAS]) then return end
	FIRST = placed[CB.EXTRAS].first
	local bars = pageUnit.actionBars
	local row = buildRow("SimpleControllerBarsExtras", pageUnit)
	local owner = CreateFrame("Frame")
	local apply = buildCasts(row, owner)
	local bindScreen = GamepadActionBarEditFrame and buildBindScreen(GamepadActionBarEditFrame)
	-- Our overrides raise UPDATE_BINDINGS too: they are set again only when the
	-- player's own bindings (GetBindingKey reads no overrides) have changed.
	local was
	local function refresh()
		CB.AfterCombat(function()
			local bound, all = keys(), {}
			for i = 1, COUNT do all[i] = table.concat({ GetBindingKey(command(i)) }, " ") end
			local now = table.concat(all, ";")
			if now ~= was then
				was = now
				apply(bound)
				if bindScreen then bindScreen(bound) end
			end
			CB.Put(bars, row.bar, 0, -BELOW_BOTTOM, CB.EXTRAS)
			CB.ButtonIcons(row.bar)
		end)
	end
	refresh()
	CB.OnRelayout(function()
		was = nil
		refresh()
	end)
	for _, event in ipairs({ "UPDATE_BINDINGS", "PLAYER_ENTERING_WORLD", "EDIT_MODE_LAYOUTS_UPDATED" }) do
		owner:RegisterEvent(event)
	end
	owner:SetScript("OnEvent", refresh)
end)
