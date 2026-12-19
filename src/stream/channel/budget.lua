WC.Perf.Call("outer",function()
    cpu=cpu+1
    WC.Perf.Call("inner",function() cpu=cpu+2 end)
    cpu=cpu+1
end)
assert(WC.Perf.Used()==4)
assert(start(1,1))
WC.Stream.Tick(.016,false,8)
assert(not owned.path)
t=t+1
assert(WC.Perf.Used()==0)
fight(true)
calibrated()
play(true) play(true)
tick()
assert(WC.Stream.State().decoding)
widthCost=.25
for i=1,20 do
    t=t+.016 cpu=0
    WC.Perf.Call("Link stream",function() cpu=cpu+1 end)
    WC.Perf.Call("layout",function() cpu=cpu+4 end)
    local used,stream=WC.Perf.Used("Link stream")
    assert(used==5 and stream==1)
    limit=cpu+math.min(5-stream,8-used)
    WC.Stream.Tick(.016,false,limit)
    used,stream=WC.Perf.Used("Link stream")
    assert(used<=8 and stream<=5 and cpu<=limit)
    if #views==1 then break end
end
assert(#views==1 and #binds==1 and t>1.86)
