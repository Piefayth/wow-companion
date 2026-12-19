WowCompanion_DiskModules = {rev=5, code={Example="COUNT=1"}}
WC.Sandbox.loadModules()
local function edit(n, name, rev, remove)
    local step = {kind="module",name=name,rev=rev}
    if remove then step.remove=true else step.code="COUNT=COUNT+1" end
    local act = {kind="act",slot="",of=n,steps={step}}
    assert(not WC.Wire.Check(act,"Mail.lines"))
    assert(receive(act,"Mail.write","edit"))
end
edit(1,"Example",5)
edit(2,"Removed",4)
assert(COUNT==1)
edit(3,"Example",8)
edit(4,"Example",7)
edit(5,"Other",6)
assert(COUNT==3)
edit(6,"Example",10,true)
edit(7,"Example",9)
assert(COUNT==3)
local read = {kind="ask",key="17",lua='LATER=function() WCAnswer(true, "done") end'}
assert(receive(read,"Mail.write","read"))
assert(receive({kind="ask",key="18",lua='WCAnswer(true, "now")'},"Mail.write","read"))
assert(result.kind=="answer" and result.key=="18" and result.ok and result.text=="now")
LATER()
assert(result.kind=="answer" and result.key=="17" and result.ok and result.text=="done")
