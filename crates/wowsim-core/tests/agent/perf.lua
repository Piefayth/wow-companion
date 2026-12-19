local k = WC.Kept("Perf")
local tick = k.watcher:GetScript("OnUpdate")
local function work() CPU_TIME = CPU_TIME + 1 end
WC.Perf.Call("off", work)
tick()
assert(WC.Perf.Used()==1 and not next(k.frame) and not next(k.last))
PROFILE, PEAK = true, 0
tick()
WC.Perf.Call("on", work)
tick()
PEAK = 6
WC.Perf.Call("on", work)
tick()
assert(WowCompanionDB.perf.spikes[1].spans=="on 2.0")
PROFILE = false
tick()
assert(not next(k.frame) and not next(k.last))
