local poll, link=frames[2],frames[3]
WowCompanionLinkDB.mailOwner="Player-1"
link:OnEvent("ADDON_LOADED","WowCompanion_Link")
WC.Link.SetStrip({Post=function(value) assert(not value) end})
local got=0
WC.Link.Handle("notice",function() got=got+1 end)
local mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=1,writes={{n=1,messages={{kind="notice",text="now"}}}}}
WowCompanion_Mail=mail
C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
    LoadAddOn=function() WowCompanion_Mail=mail return true end}
link:OnEvent("PLAYER_ENTERING_WORLD",false,true)
t=t+.11 poll:OnUpdate(.11)
t=t+.03 poll:OnUpdate(.03)
assert(got==1 and WC.Link.Slots()==1)
