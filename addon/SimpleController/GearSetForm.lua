-- The gear set form by pad (2026-11-29, docs/proposals/icon-picker.md, design B).
-- Blizzard's form has its own controller support, but Classic never turns it on
-- (GiveGamepadFocus has no caller here), so the cursor cannot reach it, and its OK
-- and Cancel are hidden because that unused footer was meant to replace them.
--
-- 1. Join: as the form shows, out of a fight, its sub-section mark is taken away
--    through Blizzard's own setter (SmartNavigation_MarkFrameSubSection, validated by
--    their secure helper) and their wrapped RefreshButtonGroups rebuilds the sheet's
--    groups. The cursor then walks their own icon grid and Cross picks with their own
--    code (measured clean, 2026-11-29: issecurevariable true, no errors).
-- 2. OK and Cancel: secure buttons of ours in their place, type=click on Blizzard's
--    hidden buttons, so the press is a secure click (an insecure /run Click of their
--    OK tainted the sheet). Cross presses them through the cursor's PerformClick.
-- 3. New Set: Blizzard left it unfinished ("FIXME ADD SUPPORT"); down from the last
--    set goes to it and up from it to that set, through their jump override setter.
-- 4. Right from the grid's right-hand column goes to OK (the player's pick, 2026-11-29),
--    so saving never means scrolling to the bottom; set again as the grid scrolls.
-- 5. With the pad, landing on a set row selects it (GearSetButtonMixin:OnSmartNavSelect
--    clicks it, Cross being kept for the row's menu), so the way down to New Set leaves
--    the last set selected and lit. While the cursor is on New Set that lit bar is hidden
--    (a texture's Hide, no Lua value written); it shows again when the cursor leaves.
-- 6. Circle cancels the form, not the sheet: the cursor is the sheet's, so its Circle
--    closes the sheet. While the form is open, out of a fight, Circle is bound to our
--    Cancel stand-in (a priority override, set again whenever it is not ours, as the
--    bags' destroy prompt does) and given back as the form closes.
-- Nothing of Blizzard's is written but those sanctioned marks.

local form = GearManagerPopupFrame
local pane = PaperDollFrame and PaperDollFrame.EquipmentManagerPane
if not (form and pane and form.BorderBox and SmartNavigation and SmartNavigation_MarkFrameSubSection
	and SmartNavigation_AddJumpNavigationOverride and SMART_NAV_INPUT_DIRECTION) then return end

local box = form.BorderBox
local DOWN, UP, RIGHT = SMART_NAV_INPUT_DIRECTION.DOWN, SMART_NAV_INPUT_DIRECTION.UP,
	SMART_NAV_INPUT_DIRECTION.RIGHT

local function padUI()
	return InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled()
end

-- a secure button standing in for one of Blizzard's hidden ones
local function standIn(name, target, label)
	local b = CreateFrame("Button", name, box, "SecureActionButtonTemplate,UIPanelButtonNoTooltipTemplate")
	b:RegisterForClicks("AnyDown", "AnyUp") -- SecureActionButton_OnClick acts on one edge of the two
	b:SetAttribute("type", "click")
	b:SetAttribute("clickbutton", target)
	b:SetText(label)
	b:SetSize(78, 22)
	b:Hide()
	return b
end
local cancel = standIn("SimpleControllerGearFormCancel", box.CancelButton, CANCEL)
cancel:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -11, 13)
local okay = standIn("SimpleControllerGearFormOkay", box.OkayButton, OKAY)
okay:SetPoint("RIGHT", cancel, "LEFT", -2, 0)

-- OK is enabled only with a name (their OnTextChanged); ours follows it
okay:SetScript("OnUpdate", function(self)
	if InCombatLockdown() then return end
	local on = box.OkayButton:IsEnabled()
	if self:IsEnabled() ~= on then self:SetEnabled(on) end
end)

local function join()
	if InCombatLockdown() or not form:IsShown() or not padUI() then return end
	local standing = not box.OkayButton:IsShown()
	okay:SetShown(standing)
	cancel:SetShown(standing)
	if form.smartNavigationFocusKey ~= nil then SmartNavigation_MarkFrameSubSection(form, nil) end -- rules: ok(engine-only) out of a fight only (guarded above)
	local active = SmartNavigation.activeInfo
	if active and active.frame == CharacterFrame then SmartNavigation:RefreshButtonGroups() end -- rules: ok(engine-only) out of a fight only (guarded above)
end
-- after their OnShow, and a frame later so the grid's buttons are built
form:HookScript("OnShow", function()
	if InCombatLockdown() then return end
	C_Timer.After(0, join)
end)
form:HookScript("OnHide", function()
	if InCombatLockdown() then return end
	okay:Hide()
	cancel:Hide()
end)

-- Right from the right-hand column to OK; the grid recycles its buttons as it
-- scrolls, so the marks follow what each button holds now
local grid = form.IconSelector
local edge, edgeKey = {}, nil
local function toOkay()
	if InCombatLockdown() or not padUI() or not (grid and grid.ScrollBox) then return end
	local target = okay:IsShown() and okay or box.OkayButton
	local stride = grid.GetStride and grid:GetStride() or 10
	local frames = grid.ScrollBox:GetFrames()
	local key = tostring(target) .. #frames
	for _, b in ipairs(frames) do key = key .. ":" .. tostring(b.GetElementData and b:GetElementData()) end
	if key == edgeKey then return end
	edgeKey = key
	for b in pairs(edge) do
		SmartNavigation_ClearJumpNavigationOverridesInDirection(b, RIGHT) -- rules: ok(engine-only) out of a fight only (guarded above)
		edge[b] = nil
	end
	for _, b in ipairs(frames) do
		local i = b.GetElementData and b:GetElementData()
		if type(i) == "number" and i % stride == 0 and b:IsShown() then
			SmartNavigation_AddJumpNavigationOverride(b, RIGHT, target) -- rules: ok(engine-only) out of a fight only (guarded above)
			edge[b] = true
		end
	end
end
-- Circle to our Cancel while the form is open (6 above)
local CANCEL_KEY, CANCEL_ACTION = "PAD2", "CLICK SimpleControllerGearFormCancel:LeftButton"
local circle = CreateFrame("Frame")
local held = false
local function holdCircle()
	if InCombatLockdown() or not padUI() then return end
	if GetBindingAction(CANCEL_KEY, true) ~= CANCEL_ACTION then
		SetOverrideBindingClick(circle, true, CANCEL_KEY, "SimpleControllerGearFormCancel", "LeftButton")
	end
	held = true
end
local function freeCircle()
	if not held then return end
	if InCombatLockdown() then
		circle:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	ClearOverrideBindings(circle)
	held = false
end
circle:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	if not form:IsShown() then freeCircle() end
end)

local edgeWatch = CreateFrame("Frame", nil, form)
local since = 0
edgeWatch:SetScript("OnUpdate", function(_, dt)
	since = since + dt
	if since < 0.2 then return end
	since = 0
	toOkay()
	holdCircle()
end)
edgeWatch:SetScript("OnHide", function()
	edgeKey = nil
	freeCircle()
end)

-- New Set below the last set
local newSet = pane.NewSet
local marked = {}
local function reach()
	if InCombatLockdown() or not newSet or not padUI() then return end
	local ids = pane.equipmentSetIDs
	local last = ids and ids[#ids]
	local lastRow
	for row in pairs(marked) do
		SmartNavigation_ClearJumpNavigationOverridesInDirection(row, DOWN) -- rules: ok(engine-only) out of a fight only (guarded above)
		marked[row] = nil
	end
	for _, row in ipairs(pane.ScrollBox:GetFrames()) do
		if last and row.setID == last and row:IsShown() then lastRow = row end
	end
	if lastRow then
		SmartNavigation_AddJumpNavigationOverride(lastRow, DOWN, newSet) -- rules: ok(engine-only) out of a fight only (guarded above)
		marked[lastRow] = true
		SmartNavigation_AddJumpNavigationOverride(newSet, UP, lastRow) -- rules: ok(engine-only) out of a fight only (guarded above)
	else
		SmartNavigation_ClearJumpNavigationOverridesInDirection(newSet, UP) -- rules: ok(engine-only) out of a fight only (guarded above)
	end
end
if PaperDollEquipmentManagerPane_Update then hooksecurefunc("PaperDollEquipmentManagerPane_Update", reach) end
-- the selected bar out of sight while the cursor is on New Set (5 above)
local dimmed = {}
local dim = CreateFrame("Frame", nil, pane)
dim:SetScript("OnUpdate", function()
	local onNew = newSet and padUI() and SmartNavigation.GetCurrentButton
		and SmartNavigation:GetCurrentButton() == newSet
	for _, row in ipairs(pane.ScrollBox:GetFrames()) do
		local bar = row.SelectedBar
		if bar then
			if onNew then
				if bar:IsShown() then bar:Hide(); dimmed[row] = true end
			elseif dimmed[row] then
				dimmed[row] = nil
				if row.setID and row.setID == pane.selectedSetID then bar:Show() end
			end
		end
	end
end)

local watch = CreateFrame("Frame", nil, pane)
watch:SetScript("OnShow", function() C_Timer.After(0, reach) end)
