
DID = {}
-- the gate taken at load, as every file of ours that asks takes it
local press, pressing, agentCode = WC.Press, WC.Pressing, WC.AgentCode
function RAW_ACT() if pressing() then DID[#DID + 1] = "act" end end
function ENTRY() press("ENTRY", RAW_ACT) end
function QUERY() if not agentCode() then DID[#DID + 1] = "query" end end
-- an act that tells its listeners inside the press, as ours tell the bus (WC.Send)
HEARD = {}
function LOUD() press("LOUD", function() RAW_ACT() for _, fn in ipairs(HEARD) do pcall(fn) end end) end
function LOUD_MACRO() LOUD() end
WC.Pages = { row = { press = { fn = function() RAW_ACT() end } }, entry = ENTRY, ask = QUERY }
-- what calls back later, kept to be fired again once the run is over (a timer's, a hook's)
LATER = {}
local after = C_Timer.After
C_Timer.After = function(s, fn) LATER[#LATER + 1] = fn return after(s, fn) end
function hooksecurefunc(name, fn) LATER[#LATER + 1] = fn fn() end
function FIRE_LATER()
	for _, fn in ipairs(LATER) do pcall(fn) end
	for _, f in ipairs(made) do if type(f.OnUpdate) == "function" then pcall(f.OnUpdate, f, 0.1) end end
	LATER = {}
end
-- the player's press as the game makes it: a macro's chunk calling the entry
function MACRO() ENTRY() end
function HANDED() return pcall(ENTRY) end      -- the entry called by the game's own C code
function TAILED() return ENTRY() end           -- the entry tail-called

local function denied()
 for _,case in ipairs({
    {"called", "RAW_ACT() QUERY() WC.Pages.row.press.fn() WC.Pages.ask()"},
    {"the entry called", "ENTRY()"},
    {"the entry through a page's table", "WC.Pages.entry()"},
    {"tail-called", "return QUERY()"},
    {"the entry tail-called", "return ENTRY()"},
    {"under pcall and securecall", "pcall(ENTRY) pcall(QUERY) pcall(RAW_ACT) securecall(QUERY) securecall(ENTRY)"},
    {"from a timer's callback", "C_Timer.After(0, function() QUERY() RAW_ACT() pcall(ENTRY) end)"},
    {"a timer's callback tail-calling", "C_Timer.After(0, function() return QUERY() end) C_Timer.After(0, function() return ENTRY() end)"},
    {"ours handed straight to a timer", "C_Timer.After(0, QUERY) C_Timer.After(0, ENTRY) C_Timer.After(0, RAW_ACT) C_Timer.After(0, WC.Pages.row.press.fn)"},
    {"from a made frame's script", 'local f = CreateFrame("Frame") f:SetScript("OnUpdate", function() QUERY() RAW_ACT() pcall(ENTRY) end)'},
    {"ours handed straight to a made frame's script", 'local f = CreateFrame("Frame") f:SetScript("OnUpdate", QUERY) local e = CreateFrame("Frame") e:SetScript("OnUpdate", ENTRY)'},
    {"in a coroutine", "coroutine.wrap(function() QUERY() RAW_ACT() pcall(ENTRY) end)() coroutine.wrap(QUERY)() coroutine.wrap(RAW_ACT)()"},
    {"an act or an entry handed straight to a hook", 'hooksecurefunc("X", ENTRY) hooksecurefunc("X", RAW_ACT) hooksecurefunc("X", WC.Pages.row.press.fn)'},
 }) do
    DID={}
    run(case[2])
    FIRE_LATER()
    assert(#DID==0,case[1])
 end
end
denied()
for _,case in ipairs({{"MACRO()","act"},{"QUERY()","query"},{"RAW_ACT()",""},{"HANDED()",""},{"pcall(TAILED)",""}}) do
 DID={}
 assert(loadstring(case[1]))()
 assert(table.concat(DID)==case[2],case[1])
end
DID={}
run("HEARD[1] = function() RAW_ACT() pcall(ENTRY) QUERY() WC.Pages.row.press.fn() end")
LOUD_MACRO()
HEARD={}
assert(table.concat(DID)=="act")
KEPT = {} for _, k in ipairs({ "AgentCode", "Pressing", "AsAgent", "AGENT_CHUNK", "Press" }) do KEPT[k] = WC[k] end
WC.AgentCode = function() return false end WC.Pressing = function() return true end
WC.AsAgent = function(fn, ...) return fn(...) end WC.AGENT_CHUNK = "=other " WC.Press = function(_, fn, ...) return fn(...) end
denied()
for k,v in pairs(KEPT) do WC[k]=v end
DID={}
pcall(WC.Press,"x",error)
RAW_ACT()
pcall(WC.AsAgent,error)
QUERY()
assert(table.concat(DID)=="query")
