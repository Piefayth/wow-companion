local plan = ...
local iterations = plan.iterations or 3000
local paint = plan.paint
if paint == nil then paint = 3 end
local function sum()
    local s = 0
    for i = 1, iterations do s = s + i end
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
local switched
WowCompanionLog.SelectTab = function(...)
    switched = true
    if plan.press then work() end
    return select(...)
end
local n = 0
local child = CreateFrame("Frame", nil, WowCompanionLog)
child:SetAllPoints()
local ink = child:CreateTexture()
ink:SetAllPoints()
ink:SetColorTexture(1, 1, 1)
local background = WowCompanionLog:CreateTexture()
background:SetAllPoints()
background:SetColorTexture(1, 0, 0)
child:SetScript("OnUpdate", function()
    n = n + 1
    if n == plan.idle then background:SetColorTexture(0, 0, 1) end
    if n == plan.widget and switched then CreateFrame("Frame", nil, child) end
    if n == paint and switched then child:SetAlpha(0.5) end
    if n == plan.frame or (n > 3 and (plan.every or n % 3 == 0 and plan.third)) then work() end
end)
