cost=.125
local status,expected,n=inflate(wire,300,.5)
assert(status=="done" and n>1)
for stop=1,n-1 do
    local task=WC.Inflate.Start(wire,300)
    for i=1,stop do
        cpu=0
        assert(WC.Inflate.Step(task,.5)=="pending")
    end
    task=nil
    assert(select(2,inflate(wire,300,.5))==expected)
end
