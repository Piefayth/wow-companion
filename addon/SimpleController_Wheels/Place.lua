-- "Place on a wheel" (Keybindings > Simple Controller): with the controller's
-- cursor on a spell, a bag item, a worn item or a macro in a game window
-- (SmartNavigation's current button, only read: measured clean, 2026-11-14), the
-- key places that thing on a wheel (WCWheel.Place: open a wheel and flick, or
-- press an empty bar slot for a new one); the controller's focus leaves the
-- window, which stays open, so the bars work at once, and comes back to it when
-- placing ends. Pressed on anything else while placing, it stops. Its buttons
-- are read from the pad (SW.BoundDown): the cursor's window takes the binding.
local _, SW = ...

BINDING_NAME_SIMPLECONTROLLER_WHEELS_PLACE = "Place on a wheel"

-- the slot for a wheel and its name, or nil and why (nil, nil: not a thing)
local function Thing(button)
    local context = button.buttonContext
    if context == "ButtonContext_SpellButton" then
        local item = button:GetParent()
        local info = item and item.slotIndex and C_SpellBook.GetSpellBookItemInfo(item.slotIndex, item.spellBank)
        if not (info and info.spellID) then return nil, nil end
        if info.isPassive then return nil, info.name .. " is passive" end
        return { spell = info.spellID }, info.name
    elseif context == "ButtonContext_MacroButton" then
        local index = MacroFrame:GetMacroDataIndex(button:GetElementData())
        local name = index and GetMacroInfo(index)
        if not name then return nil, nil end
        return { macro = name }, name
    end
    local id
    if context == "ButtonContext_ContainerFrameItemButton" then
        local info = C_Container.GetContainerItemInfo(button:GetBagID(), button:GetID())
        id = info and info.itemID
    elseif context == "ButtonContext_PaperDollItemSlotButton" then
        id = GetInventoryItemID("player", button:GetID())
    else
        return nil, nil
    end
    if not id then return nil, nil end
    local name = C_Item.GetItemNameByID(id) or ("item " .. id)
    if not C_Item.GetItemSpell(id) then return nil, name .. " has no use" end
    return { item = id }, name
end

local function place()
    if InCombatLockdown() then return end
    local button = SmartNavigation and SmartNavigation:GetCurrentButton()
    if button and button:IsVisible() then
        local ok, slot, name = pcall(Thing, button)
        if ok and slot then
            local left
            if WCWheel.Place(slot, name, function() SW.ReturnFocus(left) end) then left = SW.LeaveFocus() end
            return
        elseif ok and name then
            return SW.Say("Wheel: " .. name .. ", so it cannot go on a wheel")
        end
    end
    WCWheel.CancelPlacing()
end

local wasDown = false
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
    local isDown = SW.BoundDown("SIMPLECONTROLLER_WHEELS_PLACE")
    if isDown and not wasDown then place() end
    wasDown = isDown
end)
