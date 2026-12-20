local chain, enabled = unpack(...)
local header, tile = chain[3], chain[4]
local files, events = {}, {}
local plan = Install(Specs, function(n) files[#files+1]=n end, function(event,n)
    assert(event=="ADDON_LOADED" and files[#events+1]==n)
    events[#events+1]=n
end)
SIM_MEASURE_SECRET({}, "SecretWhenUnitIdentityRestricted",false,"player")
local A, player = C_AddOns, UnitGUID("player")
assert(A.GetAddOnDependencies(tile) == header)
assert(A.GetAddOnEnableState(tile) == 2)
for i = 1, 2 do
    local ok, why = A.IsAddOnLoadable(tile, player, true)
    assert(ok == enabled)
    if not enabled then
        assert(why == "DEP_DISABLED")
        local loaded, reason = A.LoadAddOn(tile)
        assert(not loaded and reason == why)
    end
end
assert(#files==0 and #events==0)
if enabled then
    assert(A.LoadAddOn(tile))
    assert(table.concat(files,",")==table.concat(chain,",") and #events==#chain)
else
    local step, problem=plan({tile},true)
    assert(not problem and not step() and #files==0 and #events==0)
end
