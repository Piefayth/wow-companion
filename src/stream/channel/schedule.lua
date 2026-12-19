assert(start(k,q))
busy=true tick() busy=false
prior=4 tick() prior=0
assert(not owned.path)
calibrated()
play(false) play(true) play(false) play(true)
assert(#binds==0 and WC.Stream.State().streak==1 and sounds[1]==1+(q-1)%16)
