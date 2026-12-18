local r=...
r.c,r.known,r.jumps,r.to.z=0,{},{HEARTH},HEARTH.z
local text=replay(r,"landing")
assert(LAST.way.legs[1].kind=="jump" and LAST.way.legs.seconds==10,text)
local T=WC.Travel
local j=T.Plan({c=1,x=300,y=-4700},T.Data.nodes[80],nil,{run=7,swim=4.72},{},"Horde")
while not j.Step(function() return true end) do end
assert(j.legs.drops==0 and math.abs(j.legs.seconds-246.4125)<.001)
