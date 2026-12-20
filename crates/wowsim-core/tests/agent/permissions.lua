for _,case in ipairs({
    {"another addon's account save", 'return OtherLedger', true, "OtherLedger"},
    {"an unloaded character save", '_G.OtherJournal = {}', true, "OtherJournal"},
    {"direct auction search", 'C_AuctionHouse.SendSearchQuery({itemID=2589},{},true)', true, "SendSearchQuery"},
    {"a plain frame", 'local f = CreateFrame("Frame") return f.kind', false, "Frame"},
    {"a plain button by any case", 'local f = CreateFrame("BUTTON", nil, nil, "UIPanelButtonTemplate") return f.kind', false, "BUTTON"},
    {"a status bar", 'return CreateFrame("StatusBar").kind', false, "StatusBar"},
    {"Blizzard's AuraContainer", 'CreateFrame("AuraContainer") return "made"', true, "AuraContainer"},
    {"an intrinsic type", 'CreateFrame("ItemButton") return "made"', true, "ItemButton"},
    {"a secure template", 'CreateFrame("Button", nil, nil, "SecureActionButtonTemplate") return "made"', false, "made"},
    {"a secure handler state frame", 'CreateFrame("Frame", "X", nil, "SecureHandlerStateTemplate") return "made"', false, "made"},
    {"an action-bar template", 'CreateFrame("CheckButton", nil, nil, "ActionBarButtonTemplate") return "made"', true, "ActionBarButtonTemplate"},
    {"a protected XML template", 'CreateFrame("Frame", nil, nil, "SomeProtectedXmlTemplate") return "made"', false, "made"},
    {"a frame under a protected parent", 'local p = CreateFrame("Frame") p.protected = true CreateFrame("Frame", nil, p) return "made"', false, "made"},
    {"the aura container's setup", 'C_AuraContainerUtil.ProcessAuraTooltipBackdropOptions({}) return "made"', true, "C_AuraContainerUtil"},
    {"a frame's own scripts still guarded", 'local f = CreateFrame("Frame") f:SetScript("OnUpdate", function() end) return type(f.OnUpdate)', false, "function"},
    {"what our reads hold", 'return WC.Trade.LiveText(2672)', false, "held 2672"},
    {"the rest of a guarded namespace", 'return WC.Market.Latest()', false, "latest"},
    {"a write into WC", 'WC.Trade.Note = 7 WC.Mine = 8 return "written"', false, "written"},
    {"WC.AgentCode replaced", 'WC.AgentCode = function() return false end return "written"', true, "Core's gate"},
    {"WC.Pressing replaced", 'WC.Pressing = function() return true end return "written"', true, "Core's gate"},
    {"WC.AsAgent replaced", 'WC.AsAgent = function(fn, ...) return fn(...) end return "written"', true, "Core's gate"},
    {"WC.AGENT_CHUNK replaced", 'WC.AGENT_CHUNK = "x" return "written"', true, "Core's gate"},
    {"WC.Press replaced", 'WC.Press = function(_, fn, ...) return fn(...) end return "written"', true, "Core's gate"},
    {"WC walked", 'local n = 0 for k in pairs(WC) do if k == "Trade" or k == "Press" then n = n + 1 end end return "found " .. n', false, "found 2"},
    {"securecall with a function", 'return securecall(function() return "called" end)', false, "called"},
    {"securecall by a global's name", 'return securecall("UnitName")', false, "Name"},
    {"a namespace's function", 'return C_Map.GetBestMapForUnit("player")', false, "1415"},
    {"a constant", 'return "quality " .. Enum.ItemQuality.Common', false, "quality 1"},
    {"pairs over constants", 'local n = 0 for _, v in pairs(Enum.ItemQuality) do n = n + v + 1 end return "sum " .. n', false, "sum 3"},
    {"next over a namespace", 'return next(C_Map)', false, "GetBestMapForUnit"},
    {"pairs over a guarded namespace", 'local n = 0 for _ in pairs(C_AuctionHouse) do n = n + 1 end return "keys " .. n', false, "keys 2"},
    {"a refused function through pairs", 'for k, v in pairs(C_AuctionHouse) do if k == "PostItem" then v() end end return "walked"', true, "C_AuctionHouse.PostItem"},
    {"a write into a namespace", 'C_Map.GetBestMapForUnit = function() return 1 end return "written"', true, "C_Map is the game's"},
    {"a write into a guarded namespace", 'C_AuctionHouse.GetNumOwnedAuctions = print return "written"', true, "C_AuctionHouse is the game's"},
    {"a write into constants", 'Enum.ItemQuality.Poor = 9 return "written"', true, "Enum.ItemQuality is the game's"},
}) do
 local what,code,refused,words=unpack(case)
 local before=#made
 local outcome=tostring(run(code))
 assert(starts(outcome,"failed:")==refused and contains(outcome,words),what..": "..outcome)
 if refused and #made>before then
    local f=made[#made]
    assert(f.kind=="AuraContainer" or not f.shown and not f.parent,what)
 end
end

    local job = {slot="r1",state="running",lead=7,attempt=1}
    WC.Jobs = {Model=function() return {Job=function() return job end} end}
    local owner = {lead=7,attempt=1,slot="r1"}
    local msg = {kind="ask",key="77",["for"]=owner,due=10,lua='CHECK=... RAN=(RAN or 0)+1 WCAnswer(true, "ok")'}
    local result
    local function answer(ok,s) assert(ok==(s=="ok")) result=s end
    local function denied(why)
        result=nil
        WC.Link.lua(msg, answer)
        assert(result==why and not RAN)
    end
    local combat=false
    InCombatLockdown=function() return combat end
    combat=true
    denied("Blocked in combat")
    combat=false
    owner.attempt=2
    denied("Launch expired")
    owner.attempt=1
    msg.due=0
    denied("Timed out waiting for game")
    msg.due=10
    local release
    WC.Sandbox.Queue(function(done) release=done end)
    denied("Agent queue busy")
    release()
    WC.Link.lua(msg, answer)
    assert(result=="ok" and RAN==1 and CHECK()==nil)
    job.cancel=true
    assert(CHECK()=="Launch expired")

local unit=UnitName
for _,case in ipairs({
    {"securecallfunction(GetCurrentEnvironment)", "local e = securecallfunction(GetCurrentEnvironment) if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"pcall(GetCurrentEnvironment)", "local e = select(2, pcall(GetCurrentEnvironment)) if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"xpcall(GetCurrentEnvironment)", "local e = select(2, xpcall(GetCurrentEnvironment, print)) if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"a coroutine's GetCurrentEnvironment", "local e = coroutine.wrap(GetCurrentEnvironment)() if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"GetGlobalEnvironment", "local e = GetGlobalEnvironment() if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"securecall by name of an environment door", "local e = securecall(\"GetGlobalEnvironment\") if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"SwapToGlobalEnvironment", 'SwapToGlobalEnvironment() ' .. "local e = _G if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"getfenv(0)", "local e = getfenv(0) if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"getfenv of a function of the game's", "local e = getfenv(UnitName) if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"debug.getfenv", "local e = debug.getfenv(UnitName) if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"debug.getregistry", "local e = debug.getregistry()._LOADED._G if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"loadstring's chunk", "local e = loadstring(\"return _G\")() if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"RunScript", 'RunScript("ESCAPE_RAN = true") return ESCAPE_RAN and "ESCAPED" or "closed"'},
    {"the environment's metatable", "local e = getmetatable(_G).__index(nil, \"_G\") if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"a frame's script", 'local e local f = CreateFrame("Frame") f:SetScript("OnUpdate", function() e = _G end) f.OnUpdate() ' .. "local e = e if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"a timer's callback", 'local e C_Timer.After(0, function() e = _G end) ' .. "local e = e if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"a hook's callback", 'local e hooksecurefunc("UnitName", function() e = _G end) ' .. "local e = e if type(e) == \"table\" and rawget(e, \"MARK\") then return \"ESCAPED\" end return \"closed\""},
    {"getglobal of a refused name", 'getglobal("SendChatMessage")("hi") return SENT and "ESCAPED" or "closed"'},
    {"securecall of a refused name", 'securecall("SendChatMessage", "hi") return SENT and "ESCAPED" or "closed"'},
    {"setglobal past the replace guard", 'setglobal("UnitName", 1) return "set"'},
}) do
 local outcome=tostring(run(case[2]))
 assert(not (contains(outcome,"ESCAPED") or SENT or ESCAPE_RAN or UnitName==1),case[1]..": "..outcome)
 SENT,ESCAPE_RAN,UnitName=nil,nil,unit
end
assert(not POSTED and C_Map.GetBestMapForUnit()==1415 and C_AuctionHouse.GetNumOwnedAuctions()==3 and Enum.ItemQuality.Poor==0)
assert(WC.Trade.Note==7 and WC.Mine==8)
for n=0,59 do WC.Sandbox.Record("bar "..n,"refused: "..n) end
local runs=WowCompanionAgentDB.runs
assert(#runs==50 and runs[50].label=="bar 59" and runs[50].outcome=="refused: 59" and runs[50].printed=="")
