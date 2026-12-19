local random=math.random
local spare
function noise(sd)
    local v=spare
    if v then spare=nil return sd*v end
    local a=2*math.pi*random()
    local r=math.sqrt(-2*math.log(1-random()))
    spare=math.sin(a)*r
    return sd*math.cos(a)*r
end
