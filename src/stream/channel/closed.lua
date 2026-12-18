files.Cal=string.rep("a",260)
assert(start(1,1))
tick() tick()
assert(not WC.Stream.State().armed and #binds==0 and serial==0)
files.Cal=ramp
assert(start(1,1)) calibrated()
play(true)
missing=true t=t+.26 tick() missing=false
assert(WC.Stream.State().streak==0 and #timers==0)
t=t+.16 play(true) play(true)
failFont=true tick() failFont=nil
assert(WC.Stream.State().spent==1 and not start(1,1) and #views==0)
assert(start(2,2))
assert(not WC.Stream.Join(nil,6) and not WC.Stream.State().armed)
assert(not WC.Stream.Join(ad(2,2),6))
local wrong=ad(2,2)
wrong.generation=2
assert(not WC.Stream.Join(wrong,7))
assert(WC.Stream.Join(ad(12,3),8))
bg="0" IsWindowFocused=nil
assert(not WC.Stream.Join(ad(2,2),9))
