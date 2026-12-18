debug = nil -- the WoW client does not ship the desktop debug library
CLOCK, FIGHT = 0, false
debugprofilestop = function() CLOCK = CLOCK + 0.1 return CLOCK end
InCombatLockdown = function() return FIGHT end
local frame = { shown = true, events = {} }
function frame:Hide() self.shown = false end
function frame:Show() self.shown = true end
function frame:IsShown() return self.shown end
function frame:RegisterEvent(e) self.events[e] = true end
function frame:UnregisterEvent(e) self.events[e] = nil end
function frame:UnregisterAllEvents() self.events = {} end
function frame:SetScript(k, fn) if k == "OnUpdate" then self.update = fn elseif k == "OnEvent" then self.onEvent = fn end end
CreateFrame = function() RUNNER = frame return frame end
PROBLEMS = {}
WC = { Problem = function(text) PROBLEMS[#PROBLEMS + 1] = text end }
