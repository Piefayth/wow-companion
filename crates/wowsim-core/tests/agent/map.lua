WC.StartupDeclare("Map/index awaiting zone data", "Map and index warm")
WC.StartupWatch({start="PLAYER_ENTERING_WORLD", stop="Map and index warm", cutoff="Map/index awaiting zone data",
 label="World to map/index", cutoffLabel="World to map/index waiting"})
t=101;fire("PLAYER_ENTERING_WORLD");WC.StartupMark("Map/index awaiting zone data",3)
t=101.02;frame:OnUpdate();assert(not frame.OnUpdate)
assert(WC.StartupText():find("Map and index warm: not observed",1,true))
WC.StartupMark("Map and index warm",7)
assert(WC.StartupText():find("World to map/index waiting: 1 frame intervals",1,true))
