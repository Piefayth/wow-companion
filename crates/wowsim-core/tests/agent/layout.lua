WINDOW:SetScript("OnAttributeChanged", function(self, key, val)
    if key == "tab" then
        for i, p in pairs(self.pages) do
            p:SetShown(i == val)
            if p.host and p.host.head then p.host.head:SetShown(i == val) end
        end
    end
end)
WINDOW.tabOpts = { [1] = { isChat = true, onLayout = layoutChatRoom } }
WC.WindowKeys.PublishSlots = publishSlots
WC.Module("ChatTabSlots"):On("PANEL_SLOTS_CHANGED", publishSlots)
WC.CanShowPassive = function() return true end
function WINDOW.UpdateTabCombat() end
function WINDOW.placeRoom(publication) WC.Window.LayoutRoom(WINDOW, publication) end
WC.Module("RequestBox"):On("INPUT_MODE", function() WINDOW.placeRoom() end)
function FOCUS_LOG() FOCUSED_FRAME = WINDOW WINDOW.placeRoom() end
function FOCUS_PANEL() FOCUSED_FRAME = WowCompanionPanel WINDOW.placeRoom() end
