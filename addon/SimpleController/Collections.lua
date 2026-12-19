-- Collections has drag sources but no controller Bind action. Read the focused
-- row, not the preview: walking the list need not change the selected mount.
local _, SC = ...

-- Pickup takes a display index, which a search or filter can recycle while the
-- editor is open. Never pick up the new occupant of the old row.
local function pickupMount(index, id)
	if C_MountJournal.GetDisplayedMountID(index) == id then C_MountJournal.Pickup(index) end
end

-- Return the preview and the journal's drag operation. No cursor changes until
-- the destination press, and no saved references to recycled list buttons.
local function focused()
	if not CollectionsJournal or not CollectionsJournal:IsVisible() or InCombatLockdown() then return end
	local m = GamepadMode and GamepadMode.FrameControlsManager
	if not m or not m.isUIFocused or m.focusedFrame ~= CollectionsJournal or m:IsFrameSuspended()
		or GetCurrentKeyBoardFocus() or GetCursorInfo() then return end
	local button = SmartNavigation:GetCurrentButton()
	if not button or (button.IsForbidden and button:IsForbidden()) or not button:IsVisible() then return end
	if MountJournal and RegionUtil.IsDescendantOf(button, MountJournal.ScrollBox) then
		local row = button.DragButton and button or button:GetParent()
		if not row.mountID or not row.index then return end
		local name, _, icon, _, _, _, _, _, _, _, owned, id = C_MountJournal.GetDisplayedMountInfo(row.index)
		if owned and id == row.mountID and not C_MountJournal.NeedsFanfare(id) then
			return name, icon, pickupMount, row.index, id
		end
	elseif PetJournal and RegionUtil.IsDescendantOf(button, PetJournal.ScrollBox) then
		local row = button.dragButton and button or button:GetParent()
		local id = row.owned and row.petID
		if id and not C_PetJournal.PetIsRevoked(id) and not C_PetJournal.PetNeedsFanfare(id) then
			local _, custom, _, _, _, _, _, name, icon = C_PetJournal.GetPetInfoByPetID(id)
			return custom or name, icon, C_PetJournal.PickupPet, id
		end
	elseif ToyBox and button:GetParent() == ToyBox.iconsFrame then
		local id = button.itemID
		if id and id > 0 and PlayerHasToy(id) and not ToyBox.fanfareToys[id] then
			local _, name, icon = C_ToyBox.GetToyInfo(id)
			return name, icon, C_ToyBox.PickupToyBoxItem, id
		end
	end
end

-- The editor owns Square only while its prompt is visible. Don't register
-- anything with Blizzard's focus manager or change the journal's bindings.
function SC.CollectionPrompt(legend, bind)
	local key, target = "PAD3", "SimpleControllerBindCollection"
	local command = "CLICK " .. target .. ":LeftButton"
	local prompt = legend(UIParent)
	prompt:Hide()
	local press = CreateFrame("Button", target, UIParent)
	press:EnableMouse(false)
	press:RegisterForClicks("AnyDown")
	local function release()
		if not prompt:IsShown() then return end
		prompt:Hide()
		ClearOverrideBindings(press)
	end
	press:SetScript("OnClick", function()
		if not prompt:IsShown() or InCombatLockdown() then return end
		local name, icon, func, a, b = focused()
		release()
		if name then bind({ preview = { name = name, icon = icon }, func = func, params = { a, b } }) end
	end)
	return function(available)
		if not available or not focused() then return release() end
		if not prompt:IsShown() then
			prompt.Set({ { key, CONTEXT_ACTION_LABEL_BIND_TO_GAMEPAD_ACTION_BAR } })
			prompt:SetPoint("TOPLEFT", CollectionsJournal, "BOTTOMLEFT")
			prompt:Show()
		end
		if GetBindingAction(key, true) ~= command then
			SetOverrideBindingClick(press, true, key, target, "LeftButton")
		end
	end
end
