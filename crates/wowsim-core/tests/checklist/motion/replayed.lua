local ran = 0
WC.Background(function() ran = ran + 1 return true end)
for _ = 1, 3 do if RUNNER.shown then RUNNER.update(RUNNER) end end
assert(ran == 1)
