local function wrap(a) return (a+math.pi)%(2*math.pi)-math.pi end
for _,hz in ipairs({30,60,144}) do
    local prev
    local gaps,matched,before,after,maxOld,maxNew=0,0,0,0,0,0
    for _,r in ipairs(...) do
        local f=r.facing
        local route=r.companion_state=="route"
        local a=route and r.companion_angle~="-" and assert(tonumber(r.companion_angle))
        if route and not a then gaps=gaps+1 end
        local moving=r.speed>0 and r.polestar_state=="travel" and r.polestar_angle~="-"
        if not prev or r.leg~=prev.leg then trip() prev=nil end
        local span=prev and r.seconds-prev.seconds or 1/hz
        local frames=span*hz
        local n=math.floor(frames)
        if frames-n>.5 or frames-n==.5 and n%2==1 then n=n+1 end
        n=math.max(1,n)
        local face=prev and prev.facing or f
        local h
        for j=1,n do h=draw(a and a+f or nil,face+wrap(f-face)*j/n,span/n) end
        if prev and moving and prev.moving and a and prev.a and span<=.16 and math.abs(wrap(f-face))<=math.rad(10) then
            local old,new=math.abs(math.deg(wrap(a-prev.a))),math.abs(math.deg(wrap(h-prev.h)))
            matched=matched+1
            before,after=before+(old>90 and 1 or 0),after+(new>90 and 1 or 0)
            maxOld,maxNew=math.max(maxOld,old),math.max(maxNew,new)
        end
        prev={leg=r.leg,seconds=r.seconds,facing=f,a=a,h=h,moving=moving}
    end
    assert(matched>0)
    print(hz,"Hz",matched,"matched, >90 degrees",before,after,"maximum",maxOld,maxNew,"gaps",gaps)
end
