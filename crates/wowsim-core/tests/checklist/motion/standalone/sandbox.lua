assert(WowCompanionAgentDB.mailOwner == "Player-A" and WowCompanionAgentDB.lines[""] == 5)
assert(WowCompanionAgentDB.context == "previous export")
assert(WowCompanion_ExportText("blocked"):find("previous audit", 1, true))
assert(WowCompanionAgentDB.kitTrace == nil)
local code = [[
    assert(WCWheel and type(WCWheel.Set) == "function", "WCWheel missing")
    assert(WC.Style and type(WC.Style.Font) == "function", "WC.Style.Font missing")
    assert(WC.SettingsPage and type(WC.SettingsPage.Add) == "function", "WC.SettingsPage missing")
    assert(WC.Mail and type(WC.Mail.Taking) == "function", "WC.Mail.Taking missing")
    assert(type(WC.Market.Search) == "function", "WC.Market.Search missing")
    assert(not pcall(function() return WowCompanionAgentDB end))
    assert(not pcall(CreateFrame, "Frame", "WowCompanionNavKnown"))
    assert(not WC.AgentStore and not WC.Saved)
    assert(not pcall(function() WC.AgentStore = {} end))
    assert(not pcall(function() WC.Saved = print end))
    local db = WC.Settings("Probe", { count = 0 })
    db.count = db.count + 1
    local ok = pcall(function() C_AuctionHouse.SendSearchQuery({ itemID = 2589 }, {}, true) end)
    assert(not ok, "direct C_AuctionHouse.SendSearchQuery must stay refused")
    return "ok"
]]
assert(WC.Link.Dispatch({kind="act", slot="", of=1, steps={{kind="lua", code=code}}}, "Mail.write", "act"))
local runs = WC.Sandbox.Runs()
assert(runs[#runs].outcome == "ran, returned ok", runs[#runs].outcome)
assert(WowCompanionModulesDB.Probe.count == 3)
WC.Sandbox.Module({ name = "Probe", rev = 1, code = [[
    for i = 1, C_AddOns.GetNumAddOns() do
        for _, field in ipairs({ "SavedVariables", "SavedVariablesPerCharacter" }) do
            for name in (C_AddOns.GetAddOnMetadata(i, field) or ""):gmatch("[^,%s]+") do
                local read, err = pcall(function() return _G[name] end)
                assert(not read and err:find(name, 1, true), name)
                local write, why = pcall(function() _G[name] = {} end)
                assert(not write and why:find(name, 1, true), name)
            end
        end
    end
    local db = WC.Settings("Probe")
    db.count = db.count + 1
]] })
assert(runs[#runs].outcome == "ran", runs[#runs].outcome)
assert(WowCompanionModulesDB.Probe.count == 4)
