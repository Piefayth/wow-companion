assert(RUNNER.shown, "re-run with deferred job must keep/wake the runner")
assert(RUNNER.events.GLOBAL_MOUSE_DOWN and RUNNER.events.GLOBAL_MOUSE_UP,
    "re-run with deferred background job must watch mouse events")
for _ = 1, 5 do
    if RUNNER.shown then RUNNER.update(RUNNER) end
end
assert(STEP == 2, "deferred job stayed at step " .. tostring(STEP))
assert(not RUNNER.shown, "runner did not sleep after deferred job finished")
assert(not RUNNER.events.GLOBAL_MOUSE_DOWN and not RUNNER.events.GLOBAL_MOUSE_UP,
    "mouse watch stayed registered after deferred job finished")
