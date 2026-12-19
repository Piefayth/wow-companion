local model=WC.JobsModel.new({store={},lines={},now=GetTime,wall=time,
    heard=function() return not stale end})
preview=function(v) model:Preview(v) end
listeners.STREAM_PAUSED=function() model:Preview(nil) end
model:Mail({{kind="job",job=42,state="running",slot="",lead=42,attempt=1}})
assert(WC.Stream.Join(ad(1,1),1))
calibrated() play(true) play(true) drain(1)
assert(model.views[""].caption=="Hi")
WC.Strip={Post=function() error("unexpected resync") end}
t=t+.26 tick()
assert(WC.Stream.State().playing)
fight(true)
t=t+.16 table.remove(timers,1)()
assert(WC.Stream.State().streak==1 and model.views[""].caption=="Hi")
play(true) drain(2)
assert(model.views[""].caption=="Working" and WC.Stream.State().next_slot==3)
fight(false)
assert(clears==0 and #binds==2 and #views==2)
WC.Strip=nil
stale=true tick()
assert(not next(model.views) and not WC.Stream.State().armed)
stale=false
WC.Send("COMPANION_HEARD",true)
assert(WC.Stream.State().armed)
-- Finishing all jobs keeps Stream armed for idle/cross-slot panel updates.
model:Mail({{kind="job",job=42,state="answered",slot=""}})
assert(WC.Stream.State().armed)
