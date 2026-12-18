local bar=WC.Style.Progress(UIParent)
local gone=0
local function done() gone=gone+1 end
local function step(n) for _=1,n do WC.Motion.Step(.05) end end
bar:Show(); bar:Set(1,2); bar:End(done)
assert(not bar:GetScript("OnUpdate"))
step(6); assert(bar.ending and bar:GetAlpha()==1)
step(2); assert(math.abs(bar:GetAlpha()-.5)<1e-6)
bar:Set(1,3); step(5)
assert(not bar.ending and gone==0 and bar:IsShown() and bar:GetAlpha()==1)
bar:End(done); step(10)
assert(gone==1 and not bar.ending and not bar:IsShown())
bar:Show(); bar:End(done); step(1); bar:Hide(); step(12)
assert(gone==2 and not bar.ending and not bar:IsShown())
