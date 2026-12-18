WC.WindowStore.SetBuilt(CHAT); WC.WindowStore.SetWindowBuilder(function() return CHAT end); WowCompanion_ViewSlot = function() return SLOT end
CHAT.pages = { [1] = CHAT }
CHAT.pad = {
    squarePress = function(down) WC.Jobs.CancelPress(down) end,
    cancelHold = function() WC.Jobs.ResetCancel() end,
    menu = true,
    openMenu = function() end,
    prompts = function() return { WC.Jobs.CancelPrompt() } end,
}
