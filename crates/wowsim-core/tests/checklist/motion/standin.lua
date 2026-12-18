local combat, afterQ = false, {}
InCombatLockdown = function() return combat end
C_Timer = { After = function(_, fn) fn() end }
geterrorhandler = function() return function(e) error(e, 0) end end
SetUIPanelAttribute = function() end
GetUIPanelLayoutAttribute = function() return 0 end
local theirs = CreateFrame("Frame", "BlizzAH")
local win = CreateFrame("Frame", "WowCompanionLog")
win.AtLeast = function() end
theirs:Hide() win:Hide()
CLOSED_BY_DEF, SHOWS = 0, 0
OPEN_PLACE = true
WC = {
    Mouse = function() return true end,
    Window = { Get = function() return win end, Built = function() return win end },
    Pages = { ShowTab = function() end },
    Companion = { window = function() return win end, ShowTab = function() end },
    PanelShown = function(f) return f:IsShown() end,
    ShowPanel = function(f) if not f:IsShown() then f.opening = (f.opening or 0) + 1 end f:Show() end,
    HidePanel = function(f) f:Hide() end,
    OutOfCycle = function() end,
    AfterCombat = function(fn) if combat then afterQ[#afterQ + 1] = fn else fn() end end,
}
THEIRS, WIN, AFTERQ = theirs, win, afterQ
SET_COMBAT = function(v) combat = v end
