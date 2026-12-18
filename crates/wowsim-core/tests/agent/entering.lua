t=200; fire("PLAYER_ENTERING_WORLD")
assert(not frame.OnUpdate)
assert(not WC.StartupText():find("World to map/index", 1, true))
