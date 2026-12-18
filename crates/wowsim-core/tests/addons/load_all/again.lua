local sources = ...
local travel, pack = "WowCompanion_Travel", "WowCompanion_Walk0"
local file = travel .. "/Walk.lua"
function WC.Saved(_, name) _G[name] = _G[name] or {} end
local ground, map
local function load(name)
    if name == travel then
        assert(loadstring(sources.walk, "@"..file))()
        ground, map = WowCompanionGroundDB, {}
        ground[0] = map
    elseif name == pack then
        assert(loadstring(sources.map, "@Map.lua"))()
    else
        assert(name=="WowCompanion", "loaded "..name.." with disabled header")
    end
end
local plan = Install(Specs, load, function() end)
local roots = {}
for name in pairs(Specs) do roots[#roots+1]=name end
local next, problem = plan(roots)
assert(not problem and next()=="WowCompanion" and not next(), problem)
local next, problem = plan(roots,true)
assert(not problem,problem)
while next() do end
local function checkPack()
    local present,finished=C_AddOns.IsAddOnLoaded(pack)
    assert(present and finished)
    assert(WowCompanionGroundDB==ground and ground[0]==map)
end
checkPack()
local runFile = assert(loadstring("local handlers={}\n"..sources.dev.."\nreturn runFile"))()
local bad,changes = sources.walk:gsub("T%.Maps = T%.Maps or {}", "T.Maps = {}")
assert(changes==1)
for i,source in ipairs({sources.walk,bad}) do
    assert(loadstring(sources.check))()
    local signature=table.concat(DEVCHECK_SIG(),"\n")
    collectgarbage()
    BORN=BORN+1
    local compare=snapshot(file)
    runFile(assert(loadstring(source,"@Interface\\AddOns\\WowCompanion_Travel\\Walk.lua")),travel)
    local lost=compare()
    assert(table.concat(DEVCHECK_SIG(),"\n")==signature)
    local path=lost()
    assert((i==1 and not path) or (i==2 and path and path:find("Maps")),tostring(path))
    checkPack()
end
