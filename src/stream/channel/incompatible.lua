local poll, link=frames[2],frames[3]
WowCompanionLinkDB.mailOwner="Player-1"
link:OnEvent("ADDON_LOADED","WowCompanion_Link")
WC.Link.SetStream(WC.Stream)
WC.Link.Unheard=function() return nil end
local status, calls={},0
WC.Say=function(text) table.insert(status,text) end
local function count() calls=calls+1 end
WC.Link.Handle("notice",count)
WC.Link.Handle("panel",count)
listeners.JOBS=count
local msg={kind="notice",text="old"}
local mail={owner="Player-1",set=0,session=1,bell=1,stream=ad(1,1),
    state={{key="panel.main",v=1,msg={kind="panel",slot="main",rev=1,page=1,title="old"}}},
    lines={msg},jobs={},writes={{n=1,messages={msg}}}}
WowCompanion_Mail=mail
C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
    LoadAddOn=function() WowCompanion_Mail=mail return true end}
link:OnEvent("PLAYER_ENTERING_WORLD",false,true)
local function read(v,n)
    mail.v,mail.bell=v,n
    t=t+.11 poll:OnUpdate(.11)
    t=t+.03 poll:OnUpdate(.03)
end
read(nil,1)
read(WC.Wire.Version+1,2)
assert(calls==0 and not WC.Stream.State().armed)
assert(#status==1 and status[1]=="Messages are in a newer format. Update the companion and addons together, then /reload.")
mail.state,mail.writes={},{}
read(WC.Wire.Version,3)
assert(WC.Stream.State().armed)
read(nil,4)
WC.Send("COMPANION_HEARD",true)
assert(not WC.Stream.State().armed and WC.Stream.State().reason=="unavailable" and #status==1)
