local combat = false
InCombatLockdown = function() return combat end
GetTime = function() return 100 end
C_Timer = { After = function(d, fn) fn() end }
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
GetBindingAction = function() return "" end
local win = CreateFrame("Frame", "WowCompanionLog")
win.convTitle = CreateFrame("Frame", nil, win)
win.convButtons = { [""] = win.convTitle }
WowCompanion_ViewSlot = function() return "" end
WowCompanion_Glyph = function(k) return k end
WowCompanionLinkDB = {loads = 7}
COMMANDS = {}
RENAMED = 0
BUS = {}
ROWS = {}
WC = {
    Strip = { Post = function(c) COMMANDS[#COMMANDS + 1] = c end },
    Saved = function() end,
    Mouse = function() return true end,
    InCombat = function() return InCombatLockdown() end,
    Companion = { built = function() return win end },
    SettingsPage = { Add = function(r) ROWS[#ROWS + 1] = r end, Refresh = function() end },
    Link = { Settings = function() return {} end, Binding = function(n) return n end, Loads = function() return WowCompanionLinkDB.loads end },
    Pad = { Chord = function() return {} end, State = function() return nil end },
    Send = function() end,
    Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {}; table.insert(BUS[ev], fn) end } end,
}
TEST_WIN = win
