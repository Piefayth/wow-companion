function IsLoggedIn() return true end
FIRE("VARIABLES_LOADED")
FIRE("PLAYER_LOGIN")
FIRE("PLAYER_ENTERING_WORLD", true, false)

function down(key)
    local button = assert(_G["WCWin" .. key], key)
    button:Click("LeftButton", true)
    return button
end
function tap(key)
    down(key):Click("LeftButton", false)
end
function inputMode(mouse)
    SetMouseMode(mouse)
    FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
    FIRE("INPUT_INTERFACE_STYLE_CHANGED")
    FIRE("INPUT_METHOD_CHANGED")
    WC.Send("INPUT_MODE_CHANGED", WC.Mouse())
    local win = WC.Window.Built()
    if not mouse then GamepadMode.FrameControlsManager:SetFocus(win) end
    WC.Window.LayoutRoom(win)
end
