local poll, link=frames[2],frames[3]
WowCompanionLinkDB.mailOwner="Player-1"
link:OnEvent("ADDON_LOADED","WowCompanion_Link")
local mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=1,
    writes={{n=1,messages={{kind="notice",text="old"}}}}}
WowCompanion_Mail=mail
C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
    LoadAddOn=function() WowCompanion_Mail=mail return true end}
local got={}
WC.Link.Handle("notice",function(m) table.insert(got,m.text) end)
link:OnEvent("PLAYER_ENTERING_WORLD",true,false)
local function read(n)
    mail.bell=n
    t=t+.11 poll:OnUpdate(.11)
    t=t+.03 poll:OnUpdate(.03)
end
read(1)
assert(#got==0,"a false ring dispatched the boot file")
read(4) read(4)
assert(#got==0,"a single late publication was admitted")
mail.writes={{n=3,messages={{kind="notice",text="early"}}},{n=5,messages={{kind="notice",text="now"}}}}
read(5) read(5)
assert(table.concat(got,",")=="early,now","the whole current backlog must run once")
