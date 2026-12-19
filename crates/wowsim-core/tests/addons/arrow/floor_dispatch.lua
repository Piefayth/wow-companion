local x,y,z = unpack(...)
local T,p,hold = WC.Travel,Player,{}
while not T.Load(1,x,y,hold) do end
-- (the floor at the measured height, located afresh: what the start must stand on)
local floor = assert(T.Locate(1,x,y,z)).p
p.cont,p.north,p.west,p.speed,p.run = 1,x,y,0,7
Maps[3000]={name="Aim",cont=1,north0=-1197,west0=29}
ARROW_FRAME.IsVisible=ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
local plans,asks,done=0,0
T.Plan=function(src)
    assert(src.x==p.north and src.p==floor and src.z==z, "unresolved or stale start")
    plans=plans+1
    return {Step=function() return true end,reason=T.UNKNOWN_FLOOR}
end
Harvest={Height=function(cb)
    asks=asks+1
    if asks==1 then return false,"busy" end
    assert(not done, "replaced accepted height request")
    done=cb
    return true
end}
local function tick()
    Clock=Clock+16
    ARROW_FRAME:OnUpdate(.016)
    RunJobs()
    return WC.Arrow.Display()
end
local function finish()
    local cb=done
    done=nil
    cb(z,.01)
end
PROVIDED.aim(3000,0,0,"test")
local a=tick()
assert(a.why=="floors" and not a.floorQuery and not WC.Arrow.At())
p.north=x+.01
tick()
assert(done and a.floorQuery and plans==0)
finish()
assert(a.z==z, "busy retry used previous position")
tick()
assert(plans==1 and a.none==T.UNKNOWN_FLOOR)
-- Lose the surface before a speed-only change.
a.at,a.z,a.ze=nil,nil,nil
p.run=14
tick()
local owner=a.floorQuery
assert(owner and plans==1)
p.north=x+.02
tick()
assert(a.floorQuery==owner and plans==1)
finish()
assert(not a.z and not a.floorQuery)
local prev, settled
for _=1,60 do
    tick()
    if #Jobs==0 and not a.floorWait then
        local sig = table.concat({ tostring(done~=nil), plans, asks, tostring(a.floorQuery~=nil), tostring(a.z) }, ":")
        if sig == prev then settled=true break end
        prev = sig
    else
        prev = nil
    end
end
assert(settled, "floor_dispatch did not settle within 60 frames")
assert(done and plans==1)
finish()
tick()
assert(plans==2 and a.planWhy=="speed")
PROVIDED.aim(3000,0,0,"next")
tick()
assert(done)
PROVIDED.release()
finish()
assert(not WC.Arrow.Display() and plans==2)
