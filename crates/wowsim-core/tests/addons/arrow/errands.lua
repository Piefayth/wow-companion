local frame
CreateFrame = function()
    frame = { shown = false, Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
        SetScript = function(s, k, fn) s[k] = fn end }
    return frame
end
GetTime = function() return 100 end
time = function() return 100 end
C_Map = { GetBestMapForUnit = function() return 1 end, GetPlayerMapPosition = function() return { x = 0, y = 0 } end }
local e1 = { id = 1, plan = "P", text = "done mid-poll", place = { npc = 1 }, at = { map = 1, x = 1, y = 1 } }
local e2 = { id = 2, plan = "P", text = "deleted mid-poll", place = { npc = 2 }, at = { map = 1, x = 2, y = 2 } }
local e3 = { id = 3, plan = "P", text = "still open", place = { npc = 3 }, at = { map = 1, x = 3, y = 3 } }
local byId = { [1] = e1, [2] = e2, [3] = e3 }
AIMS = {}
local providers = {
    nav = {
        aim = function(map, x, y, label, point)
            AIMS[#AIMS+1] = {map=map, x=x, y=y, label=label, point=point}
            return "accepted"
        end,
    },
    itemSource = {npc=function(id)
        local surface = {c=1, x=id*100, y=12, z=id+20}
        return {name="S"..id, spawns={{map=1,x=id*10,y=10,surfaces={surface}}}}
    end},
}
WC = {
    Background=function(fn)
        local f=CreateFrame()
        f:Show()
        f.OnUpdate=function() if fn(100) then f:Hide() end end
    end,
    Arrow={Trip=function()
        return {start={},jumps={},valid=function() return true end,quote=function(_,p)
            coroutine.yield()
            return {endpoint=p,seconds=10}
        end}
    end},
    Say = function() end, Problem = error,
    Use = function(cap) return providers[cap] end,
    Has = function(cap, method) return providers[cap] and providers[cap][method] ~= nil end,
    Errands = {
        Following=function() return nil end,
        Plan = function() return { e1, e2, e3 } end,
        RouteRecord = function() return RESULT end,
        Here = function() return { map = 1, x = 0, y = 0 } end,
        Get = function(id) return byId[id] end,
        MarkRouted = function() end, SaveRoute = function(_,r) RESULT=r end,
        Changed = function() end,
        MinutesText = function() return "1m" end,
    },
}
function debugprofilestop() return 0 end
_G.ROUTE_FRAME = function() return frame end
_G.TEST_E = { e1, e2, e3, byId }
