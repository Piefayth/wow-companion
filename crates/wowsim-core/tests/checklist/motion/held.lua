local bgK = WC.Kept("Background")
assert(bgK.runner:IsShown(), "runner must stay shown while hold continues across reload")
bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
assert(SCROLLS == 1 and OLD_REPEAT_COUNT() == 0,
    "new repeatHeld must take over on reload (scrolls=" .. SCROLLS .. ", old=" .. OLD_REPEAT_COUNT() .. ")")
assert(not OLD_KEYS:IsShown() and not OLD_KEYS:IsEventRegistered("UPDATE_BINDINGS") and OLD_KEYS:GetScript("OnUpdate") == nil,
    "predecessor K.keys frame must be retired on reload")
-- Release Down.
WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", false)
assert(bgK.repeatInput == nil, "stale repeatInput remained after release")
assert(not bgK.runner:IsShown(), "runner remained shown after release")
assert(not OLD_MOUSE:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not OLD_MOUSE:IsEventRegistered("GLOBAL_MOUSE_UP"),
    "predecessor Window/Mouse stayed registered for mouse events")
assert(OLD_MOUSE:GetScript("OnEvent") == nil, "predecessor Window/Mouse kept its OnEvent script")
for _, f in ipairs(ALL_FRAMES) do
    assert(not f:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not f:IsEventRegistered("GLOBAL_MOUSE_UP"),
        "stale global mouse listener remained registered after release")
end
-- A button release whose press already acted and queued background work must not yield that work.
local ran = 0
WIN.pages.Chat.pad.crossDown = function()
    WC.Background(function() ran = ran + 1; return true end)
end
WCWinCross:GetScript("PreClick")(WCWinCross, "LeftButton", true)
WCWinCross:GetScript("PreClick")(WCWinCross, "LeftButton", false)
bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
assert(ran == 1, "dead Cross release yielded work newly scheduled by Cross down (ran=" .. ran .. ")")
WIN.pages.Chat.pad.crossDown = nil
WIN.pages.Chat.pad.move = function()
    WC.Background(function() ran = ran + 1; return true end)
end
WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", true)
WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", false)
bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
assert(ran == 2, "dead Down release yielded work newly scheduled by Down press (ran=" .. ran .. ")")
WIN.pages.Chat.pad.move = nil
