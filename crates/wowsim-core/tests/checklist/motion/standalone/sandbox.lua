local code = [[
    assert(WCWheel and type(WCWheel.Set) == "function", "WCWheel missing")
    assert(WC.Style and type(WC.Style.Font) == "function", "WC.Style.Font missing")
    assert(WC.SettingsPage and type(WC.SettingsPage.Add) == "function", "WC.SettingsPage missing")
    assert(WC.Mail and type(WC.Mail.Taking) == "function", "WC.Mail.Taking missing")
    assert(type(WC.Market.Search) == "function", "WC.Market.Search missing")
    WowCompanionAgentDB.probeLog = { "ok" }
    local ok = pcall(function() C_AuctionHouse.SendSearchQuery({ itemID = 2589 }, {}, true) end)
    assert(not ok, "direct C_AuctionHouse.SendSearchQuery must stay refused")
    return "ok"
]]
assert(WC.Link.Dispatch({kind="act", slot="", of=1, steps={{kind="lua", code=code}}}, "Mail.write", "act"))
local runs = WC.Sandbox.Runs()
assert(runs[#runs].outcome == "ran, returned ok", runs[#runs].outcome)
assert(WowCompanionAgentDB.probeLog and WowCompanionAgentDB.probeLog[1] == "ok")
