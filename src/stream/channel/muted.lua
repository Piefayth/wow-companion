t=t+.16 mask=true table.remove(timers,1)()
tick()
assert(not WC.Stream.State().armed and next(active)==nil and #binds==0 and clears==1)
failSound=nil
