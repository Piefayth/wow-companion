debug = nil
CLOCK = 0
GetTimePreciseSec = function() return CLOCK end
debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
InCombatLockdown = function() return false end
UIParent = {}
ALL_FRAMES = {}
local FM = {}
FM.__index = FM
function FM:Hide() self.shown = false end
function FM:Show() self.shown = true end
function FM:IsShown() return self.shown end
function FM:IsVisible() return self.shown end
function FM:RegisterEvent(e) self.events[e] = true end
function FM:UnregisterEvent(e) self.events[e] = nil end
function FM:UnregisterAllEvents() self.events = {} end
function FM:IsEventRegistered(e) return self.events[e] == true end
function FM:SetScript(k, fn) self.scripts[k] = fn end
function FM:GetScript(k) return self.scripts[k] end
function FM:HookScript(k, fn)
    local prev = self.scripts[k]
    self.scripts[k] = function(...) if prev then prev(...) end return fn(...) end
end
function FM:RegisterForClicks() end
function FM:SetAttribute(k, v) self.attrs[k] = v end
function FM:GetAttribute(k) return self.attrs[k] end
function FM:SetAlpha(a) self.alpha = a end
function FM:GetAlpha() return self.alpha or 1 end
function CreateFrame(kind, name)
    local f = setmetatable({ kind = kind, name = name, shown = true, events = {}, scripts = {}, attrs = {} }, FM)
    ALL_FRAMES[#ALL_FRAMES + 1] = f
    if name then _G[name] = f end
    return f
end
ClearOverrideBindings = function() end
SetOverrideBindingClick = function() end
GetBindingAction = function() return "" end
SecureHandlerSetFrameRef = function() end
SecureHandlerWrapScript = function() end
RegisterStateDriver = function() end
C_Texture = { GetAtlasInfo = function() return nil end }
SCROLLS = 0
local page = { pad = { scroll = function() SCROLLS = SCROLLS + 1 end } }
WIN = CreateFrame("Frame", "WowCompanionLog")
WIN.attrs.tab = "Chat"
WIN.pages = { Chat = page }
WC = {
    Problem = function(t) error(t) end,
    Perf = { Wrap = function(_, fn) return fn end },
    Mouse = function() return false end,
    IsFocused = function(f) return f == WIN end,
    PanelShown = function() return true end,
    InCombat = function() return false end,
    AfterCombat = function(fn) fn() end,
    Module = function() return { On = function() end } end,
    WindowStore = {
        Built = function() return WIN end,
        Window = function() return WIN end,
        Panel = function() return nil end,
        PanelProvider = function() return nil end,
    },
    FocusArt = { Sync = function() end },
    AimCursor = function() end,
    Motion = {
        Group = function(_, _)
            return {
                Track = function(_, o)
                    local v = o.value or 1
                    return { Get = function() return v end, Target = function() return v end, To = function(_, x) v = x end }
                end,
                OnCommit = function() end,
                Flush = function() end,
            }
        end,
    },
}
