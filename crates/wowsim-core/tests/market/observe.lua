local H = Harvest
function H.Drunk() end
function H.FlightNode() end
function H.Professions() end
function H.HarvestRank() end
local height = H.State("Height")
function H.HeightBusy() return height.job ~= nil end
function H.CancelHeight()
    if height.job then FIX() end
end
H.Hook("close", "Height", H.CancelHeight)
function H.Height(done, rec, stationary)
    if not WAIT then return false, "unplaced" end
    local job = { stationary = stationary }
    assert(H.Write(rec, job))
    height.job = job
    function FIX(z, ze)
        height.job = nil
        done(z, ze, nil, job)
    end
    return true
end
LINES = {}
H.On("test", function(rec, written, line)
    if written then LINES[#LINES + 1] = line end
end)
function STEP()
    PX = PX + 0.01
    local f = H.Frame("Path")
    f:GetScript("OnUpdate")(f, 0.5)
end
function POLL()
    local f = H.Frame("Edges.screen")
    f:GetScript("OnUpdate")(f, 0.2)
end
FIRE("ADDON_LOADED", "Harvest")
FIRE("PLAYER_ENTERING_WORLD", true)
FIRE("LOADING_SCREEN_DISABLED")
