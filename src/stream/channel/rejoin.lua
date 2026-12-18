assert(WC.Stream.State().next_slot==3 and next(active)==nil)
t=t+.16 table.remove(timers,1)()
assert(WC.Stream.State().streak==0)
play(true) play(true)
