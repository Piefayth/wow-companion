local plan = ...
local function sum()
    local s = 0
    for i = 1, plan.iterations do s = s + i end
    return s
end
local co = coroutine.create(function()
    while true do coroutine.yield(sum()) end
end)
assert(coroutine.resume(co))
local function work()
    if plan.entries then
        local t = {}
        for i = 1, plan.entries do t[i] = i end
    elseif plan.resume then
        assert(coroutine.resume(co))
    else
        sum()
    end
end
local select = WowCompanionLog.SelectTab
WowCompanionLog.SelectTab = function(...)
    if plan.press then work() end
    return select(...)
end
local n = 0
local child = CreateFrame("Frame", nil, WowCompanionLog)
child:SetAllPoints()
local ink = child:CreateTexture()
ink:SetAllPoints()
ink:SetColorTexture(1, 1, 1)
child:SetScript("OnUpdate", function()
    n = n + 1
    if n == plan.paint then child:SetAlpha(0.5) end
    if n == plan.frame or (n > 3 and (plan.every or n % 3 == 0 and plan.third)) then work() end
end)
