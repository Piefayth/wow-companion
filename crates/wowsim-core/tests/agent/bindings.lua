local n = LOOKUPS
FIRE("UPDATE_MACROS")
RUN_TIMERS()
COUNT_SC = COUNT_SC or #FRAMES
assert(#FRAMES==COUNT_SC and LOOKUPS==n+1)
assert(#WCWheelRing.hooks.OnAttributeChanged==1 and HOOKS==3)
local watcher = SimpleControllerChatWatcher
assert(SimpleControllerSpinDriver.events.PLAYER_LOGIN and watcher.scripts.OnUpdate)
watcher.scripts.OnUpdate(watcher)
assert(COUNT_BINDINGS(watcher)==1)
