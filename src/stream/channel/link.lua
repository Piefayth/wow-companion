WC.Link.SetStream(WC.Stream)
WC.Link.Unheard=function() return nil end
function UnitGUID() return "Player-1" end
local poll, link=frames[2],frames[3]
link:OnEvent("ADDON_LOADED","WowCompanion_Link")
WowCompanionLinkDB.mailOwner="Player-1"
WowCompanion_Mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=3,stream=ad(1,1)}
C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
    LoadAddOn=function() WowCompanion_Mail=mail return true end}
link:OnEvent("PLAYER_ENTERING_WORLD")
assert(not WC.Stream.State().armed)
local function receive(n,k)
    mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=n,stream=ad(k,k)}
    t=t+.11 poll:OnUpdate(.11)
    t=t+.03 poll:OnUpdate(.03)
end
receive(3,1)
assert(WC.Stream.State().next_slot==nil)
receive(4,2)
assert(not WC.Stream.State().armed and not WC.Stream.State().next_slot)
receive(4,3)
assert(not WC.Stream.State().armed)
receive(5,3)
assert(WC.Stream.State().armed and WC.Stream.State().next_slot==3 and not owned.path)
calibrated()
play(true)
t=t+.26 tick()
assert(WC.Stream.State().streak==1 and next(active) and #timers==1)
