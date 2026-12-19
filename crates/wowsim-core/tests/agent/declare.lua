WC.StartupDeclare("Journal folded", "Pack claims ready", "Item and recipe index ready",
 "Map/index awaiting zone data", "Map and index warm", "Search answered", "Walk map complete",
 "Auction orders published", "Auction names settled", "Route requested", "Route direction displayed")
WC.StartupWatch({start="PLAYER_ENTERING_WORLD", stop="Map and index warm", cutoff="Map/index awaiting zone data",
 label="World to map/index", cutoffLabel="World to map/index waiting"})
fire("ADDON_LOADED","Other"); assert(frame.events.ADDON_LOADED)
t=99.125; fire("ADDON_LOADED","WowCompanion")
t=100; fire("PLAYER_LOGIN"); fire("PLAYER_ENTERING_WORLD")
t=400; fire("PLAYER_ENTERING_WORLD"); WC.StartupMark("Search answered",3)
t=500; WC.StartupMark("Search answered",9)
t=100.01;frame:OnUpdate()
t=100.03;frame:OnUpdate()
t=100.07;frame:OnUpdate()
WC.StartupMark("Map and index warm",1411)
t=100.13;frame:OnUpdate()
assert(not frame.OnUpdate)
local s=WC.StartupText()
for _,v in ipairs({"4 frame intervals; over 16.7/33.3/50 ms: 3/2/1; worst 60.0 ms (interval 4, ending at 1.130)","ADDON_LOADED: 0.125","PLAYER_ENTERING_WORLD: 1.000","Search answered: 301.000 | 3","Walk map complete: not observed","Route requested: not observed","Route direction displayed: not observed"}) do assert(s:find(v,1,true),v) end
