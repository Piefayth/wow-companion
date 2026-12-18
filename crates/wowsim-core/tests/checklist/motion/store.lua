debug = nil
CLOCK = 0
GetTimePreciseSec = function() return CLOCK end
GetTime = function() return CLOCK end
debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
InCombatLockdown = function() return false end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
local FM = {}
FM.__index = FM
function FM:Hide() self.shown = false end
function FM:Show() self.shown = true end
function FM:IsShown() return self.shown end
function FM:RegisterEvent(e) self.events[e] = true end
function FM:UnregisterEvent(e) self.events[e] = nil end
function FM:UnregisterAllEvents() self.events = {} end
function FM:SetScript(k, fn) self.scripts[k] = fn end
function CreateFrame()
    return setmetatable({ shown = true, events = {}, scripts = {} }, FM)
end
C_Texture = { GetAtlasInfo = function() return nil end }
WC = {
    Problem = function(t) error(t) end,
    Module = function() return { On = function() end } end,
    Use = function() return nil end,
}
HarvestChecklist = {
    Sources = { TravelWaits = function() return false end, LoadTravel = function() return false end, Resume = function() end },
    Book = { Facts = function() return { npcs = {}, objects = {}, quests = {} } end, TASKS = {}, RecordKinds = function() return {} end },
    Places = { Floor = function() end, Fetch = function() end, LooksKept = function() end, Packed = function() end, OnPassDirty = function() end, OnPlaceDirty = function() end },
    Game = { Resume = function() end },
    Grid = {},
    BookFormat = {
        keyOf = function() return "k" end, me = function() end, nameOf = function() return "" end,
        zoneName = function() return "" end, player = function() return nil end,
        getWants = function() return 0 end, setWants = function() end,
    },
    BookIndex = { subscribe = function() end, install = function() end, searching = function() return false end, asked = function() return false end },
    LoadLog = {},
    JournalLive = function() return false end,
    JournalHashing = function() return false end,
    JournalRestored = function() return false end,
    Ready = function() return true end,
    ReadPublished = function() return -1 end,
    ReadProgress = function() return 0, 0 end,
    OnRecord = function() end,
    OnNpcChanged = function() end,
    Kept = function() end,
    OnReset = function() end,
    OnSeen = function() end,
    Fused = { Packs = function() return 1, 1 end },
    Claims = { ItemSeen = function() return false end, Generation = function() return 1 end },
}
