for inst=0,1 do
    local flat=Harvest.Anchors[inst]
    local anchors={}
    for i=1,#flat,4 do anchors[#anchors+1]={id=flat[i],ax=flat[i+1],ay=flat[i+2],az=flat[i+3]} end
    if inst==1 then
        local live={[23]=115.1218,[35]=414.6816,[64]=1188.8497,[44]=1997.4556,[61]=2002.5582,[80]=2642.0308,[25]=2789.9434}
        local rows={}
        for _,id in ipairs({23,35,64,44,61,80,25}) do
            for _,a in ipairs(anchors) do
                if a.id==id then rows[#rows+1]={x=1666.6,y=-4421.5,ax=a.ax,ay=a.ay,az=a.az,d=live[id]} end
            end
            if #rows==4 or #rows==7 then
                local z,ze=M.Height(rows)
                assert(math.abs(z-17.13)<=.05 and ze<=.05)
            end
        end
        assert(#rows==7)
    end
    for i=1,300 do
        local near=anchors[draw(#anchors)]
        local x,y,z=near.ax+uniform(-400,400),near.ay+uniform(-400,400),near.az+uniform(-120,120)
        local sd=pick(0,.01,.02)
        local four={}
        for j,a in ipairs(anchors) do a.d2=(a.ax-x)^2+(a.ay-y)^2 four[j]=a end
        table.sort(four,function(a,b) return a.d2<b.d2 end)
        local rows={}
        for j=1,4 do
            local a=four[j]
            rows[j]={x=x+noise(.01),y=y+noise(.01),ax=a.ax,ay=a.ay,az=a.az,d=math.sqrt(a.d2+(a.az-z)^2)+noise(sd)}
        end
        local got,ze=M.Height(rows)
        assert(math.abs(got-z)<=math.max(1,6*ze))
    end
end
assert(M.Height({{x=0,y=0,ax=30,ay=40,az=10,d=51}})==nil)
for n=0,1 do assert(M.Height({{x=0,y=0,ax=30,ay=40,az=5,d=50+n},{x=0,y=0,ax=-60,ay=80,az=5,d=100+n}})==nil) end

-- Both ranges read just short of horizontal. Each squared miss is strictly
-- convex, so symmetry fixes the height halfway up, despite very weak slopes.
local z,ze=M.Height({
    {x=0,y=0,ax=1000,ay=0,az=19,d=999.99},
    {x=0,y=0,ax=0,ay=1000,az=21,d=999.99},
})
assert(z and math.abs(z-20)<1e-4, "shallow ranges failed to settle")
local range=math.sqrt(1000^2+1)
assert(math.abs(ze-(range-999.99)*range)<1e-4, "height standard error must use the range slopes")

-- The nearest range starts at the stationary point between two mirrored
-- solutions. The sum of squared misses has a maximum there.
assert(M.Height({
    {x=0,y=0,ax=1000,ay=0,az=20,d=1000},
    {x=0,y=0,ax=0,ay=1100,az=19,d=1100.01},
    {x=0,y=0,ax=0,ay=-1100,az=21,d=1100.01},
})==nil)
