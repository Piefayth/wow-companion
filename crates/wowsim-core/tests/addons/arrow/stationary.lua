local r,ze,jumps,busy=unpack(...)
r.ze,r.busy,r.run,r.swim=ze,busy,14,4.72222
if jumps then r.jumps={HEARTH} end
r.to.z,r.to.ze=176.6,.275
r.to.surfaces={{c=1,x=r.to.x,y=r.to.y,z=r.to.z,ze=r.to.ze}}
for _,temperature in ipairs({"cold","warm"}) do
    local text,frames=replay(r,temperature)
    assert(busy<frames and frames<FRAMES,text)
    local t=TRACES[#TRACES]
    local a=t.starts[1]
    assert(t.attempts==1 and a.height=="measured" and a.z==r.z and a.ze==ze,text)
    assert(a.o~=nil and a.castOnly==false,text)
    local T,hold,cs=WC.Travel,{},1600/3/1024
    while not T.Load(1,r.x,r.y,hold) do end
    local tile=hold[4096+a.a]
    local h=T.Mesh.heightAt(tile,a.o,(r.y-tile.y0)/cs,(r.x-tile.x0)/cs)*.25
    assert(math.abs(h-r.z)<=1.5,text)
    assert(LAST.way.legs[1].kind==(jumps and "jump" or "walk") and t.result=="first direction",text)
end
