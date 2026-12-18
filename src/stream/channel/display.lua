local poll, link=frames[2],frames[3]
WowCompanionLinkDB.mailOwner="Player-1"
link:OnEvent("ADDON_LOADED","WowCompanion_Link")
WowCompanion_Mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=0}
C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
    LoadAddOn=function() return false,"failed" end}
local asked=0
function WC.Link.PromptReload() asked=asked+1 end
WC.Link.Heartbeat(true)
local ok,err=pcall(link.OnEvent,link,"PLAYER_ENTERING_WORLD",true,false)
assert(poll.OnUpdate, "painting prevented poll installation: "..tostring(err))
assert(ok,err)
for i=1,513 do t=t+.11 poll:OnUpdate(.11) end
assert(asked==1, "failed slot loads must request a reload")
