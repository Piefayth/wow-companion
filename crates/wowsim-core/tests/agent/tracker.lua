local p = { map=1411, x=12, y=14 }
local m = { p=p, yards=5, continent=1, north=3, west=4 }
local nav = { here=function() return 1, 0, 0 end }
WC.Use = function(cap) if cap=="nav" then return nav end end
function GetPlayerFacing() return 0 end
LISTS = 0
WC.Errands = {
    List=function() LISTS=LISTS+1 return {{id=1,text="Travel"}} end,
    Where=function() return p end, Measured=function() return m end,
    TrackerHidden=function() return false end, State=function() return {words="Go"} end,
    C_PLACE="",
}
WC.Tap.handler, WC.Trade = error, { As=error }
