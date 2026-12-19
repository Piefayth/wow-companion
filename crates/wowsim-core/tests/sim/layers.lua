local mv = WC.MapView(UIParent)
local function begin(n)
    local fill = {}
    for i=1,n do fill[i]={i,i+1,1,1,2,2} end
    local area = {mw=100,mh=100,fill=fill,outline={{1,1,2,1,2,2,1,2}}}
    assert(mv:Draw({map=1451,areas={area}},240,160))
    assert(mv.layCo)
end
local function finish()
    local steps = 0
    while not mv:StepLay(0) do
        steps=steps+1
        assert(steps<100)
    end
    return steps
end
begin(32)
for i=1,20 do assert(not mv:StepLay(0)) end
begin(2)
for i=1,10 do assert(not mv:StepLay(0)) end
begin(1)
finish()
assert(#mv.front.fills==20 and mv.front.fills[1]:IsShown())
for i=2,20 do assert(not mv.front.fills[i]:IsShown()) end
begin(1)
assert(finish()==5)
begin(1)
assert(finish()==5, "retired regions consumed more slices")
