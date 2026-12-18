local p=Player
p.cont,p.north,p.west=1,1707.59,-4295.71
local busy=true
Harvest={Height=function(done)
    if busy then busy=false return false,"busy" end
    done(30.9,.01)
    return true
end}
local function yes() return true end
local work=coroutine.create(function()
    local t,why=WC.Arrow.Trip(yes,yes)
    assert(t and t.start.z==30.9 and t.valid(),why)
    local b={world={c=1,x=1712,y=p.west},z=30.9}
    local outward,problem=t.quote(t.start,b)
    assert(outward and outward.endpoint.dataset==t.start.dataset,problem)
    local back=t.quote(outward.endpoint,{world=t.start,z=30.9})
    assert(back and back.endpoint.p==t.start.p and back.seconds==outward.seconds)
    p.north=p.north+1
    assert(not t.valid())
end)
while coroutine.status(work)~="dead" do assert(coroutine.resume(work)) end
