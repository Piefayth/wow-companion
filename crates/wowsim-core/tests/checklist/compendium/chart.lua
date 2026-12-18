local reads,from,to,line,w,h,strip=unpack(sample,1,7)
local out=WC.ChartLayout(reads,from,to,line,w,h,strip)
local priced,gone={},0
for _,r in ipairs(reads) do
    if from<=r.t and r.t<=to then
        if r.low then priced[#priced+1]=r end
        if r.gone>0 then gone=gone+1 end
    end
end
assert(#out.dots==#priced)
local lo,hi=out.lo,out.hi
if #priced==0 and not line then assert(not lo) return end
assert(lo and hi>lo)
for i,r in ipairs(priced) do
    local d=out.dots[i]
    assert(d.t==r.t and lo<=r.low and r.low<=hi)
    assert(math.abs(d.x-(r.t-from)/(to-from)*w)<=1e-6)
    assert(math.abs(d.y-strip-(r.low-lo)/(hi-lo)*(h-strip))<=1e-6)
    assert(d.x>=-1e-9 and d.x<=w+1e-9 and d.y>=strip-1e-9 and d.y<=h+1e-9)
end
assert(not line or lo<=line and line<=hi)
assert(#out.bars==(strip==0 and 0 or gone))
for _,b in ipairs(out.bars) do assert(b.h>0 and b.h<=strip) end
