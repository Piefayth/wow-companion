local combat, mouse, padEnabled = false, false, false
InCombatLockdown = function() return combat end
GetTime = function() return 100 end
GetCursorPosition = function() return 0, 0 end
GetPhysicalScreenSize = function() return 1920, 1080 end
InputUtil = { IsGamepadUIEnabled = function() return padEnabled end }
SimpleController = { AfterCombat = function(fn) fn() end }
BIND_CALLS = 0
SetOverrideBindingClick = function() BIND_CALLS = BIND_CALLS + 1 end
ClearOverrideBindings = function() end
RegisterStateDriver = function() end
SecureHandlerSetFrameRef = function(f, k, ref) f.attrs["ref-" .. k] = ref end
SecureHandlerWrapScript = function() end
SpellCanTargetItem = function() return false end
hooksecurefunc = function() end
CreateColor = function() return {} end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
IsShiftKeyDown = function() return false end
GRAY_FONT_COLOR = { r=0.5, g=0.5, b=0.5 }
ContainerFrameCombinedBags = CreateFrame("Frame", "ContainerFrameCombinedBags")
CharacterFrame = CreateFrame("Frame", "CharacterFrame")
LootFrame = CreateFrame("Frame", "LootFrame")
BUS = {}
LINKED = {}
WC = {
    Mouse = function() return mouse end,
    AfterCombat = function(fn) fn() end,
    Keys = function(_, map)
        if InCombatLockdown() then return end
        ClearOverrideBindings()
        for k, v in pairs(map or {}) do SetOverrideBindingClick(nil, true, k, v) end
    end,
    HasAtlas = function() return true end,
    MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
    FadeStacked = function(t) return t end,
    ChatLink = function(tip) if LINK_ON and tip then LINKED[#LINKED + 1] = tip return true end return false end,
    Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {}; table.insert(BUS[ev], fn) end } end,
    Send = function(ev, ...) for _, fn in ipairs(BUS[ev] or {}) do fn(...) end end,
    FocusArt = { Sync = function() end },
    Saved = function() end,
    Companion = { built = function() return UIParent end, window = function() return UIParent end },
}
SET_MOUSE = function(v) mouse = v end
SET_PAD = function(v) padEnabled = v end
SimpleControllerBags = {}
