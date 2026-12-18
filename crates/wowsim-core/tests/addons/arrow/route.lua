local k = WC.Kept("Route")
local me = k and rawget(k, "miniEvents")
if me and rawget(me, "OnEvent") then rawget(me, "OnEvent")(me, "PLAYER_LOGIN") end
function WC.Use(cap)
    if cap == "pins" then
        return { route = function(lines, marks)
            ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks }
            return WCPins.Route(lines, marks)
        end }
    end
end
