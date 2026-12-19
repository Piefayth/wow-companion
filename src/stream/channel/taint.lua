local secure = {UIParent=UIParent, C_Sound=C_Sound, C_Timer=C_Timer, C_CVar=C_CVar}
local before = {}
for name,root in pairs(secure) do
    before[root]={}
    for k,v in pairs(root) do before[root][k]=v end
end
function issecretvalue() return false end
function issecurevariable(root,key)
    if key==nil then return secure[root]~=nil end
    if before[root] and before[root][key]==root[key] then return true end
    return false,"test writer"
end
local runner = frames[#frames]
local function audit()
    WowCompanion_TaintAudit.Start()
    while runner.OnUpdate do runner:OnUpdate() end
    local a=WowCompanion_TaintAudit.result
    assert(a.done and a.tables==4 and a.entries>0)
    return a.count
end
C_Sound.control=true
assert(audit()==1)
C_Sound.control=nil
fight(true)
assert(start(1,1)) calibrated() play(true) play(true) drain(1)
assert(#views==1 and WC.Stream.State().next_slot==2)
WC.Stream.Stop("done")
for name,root in pairs(secure) do
    assert(_G[name]==root)
    for k,v in pairs(before[root]) do assert(root[k]==v) end
end
assert(audit()==0)
