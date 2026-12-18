WC.Link.SetStrip({Post=function(v) shown=v end})
asked=0
function WC.Link.PromptReload() asked=asked+1 end
poll,link=frames[2],frames[3]
link:OnEvent("ADDON_LOADED","WowCompanion_Link")
WowCompanionLinkDB.mailOwner="Player-1"
WowCompanion_Mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=BELL}
C_AddOns={GetNumAddOns=function() return SLOTS end,GetAddOnInfo=function() return "WowCompanion_S001" end}
link:OnEvent("PLAYER_ENTERING_WORLD",true,false)
