TAB(PAGE)
local t = TOOL
t.chosen="errand:9"
t:Draw()
local function toggle(get, set)
    local saved = get()
    local y = t.linesTop
    assert(y and y < 0)
    set(nil)
    t:Draw()
    assert(t.linesTop==y)
    local note
    for _, r in ipairs(REGIONS) do
        if r.text=="No map position" then note=r end
    end
    assert(note and note:IsVisible() and note:GetParent():GetHeight()==-y-12)
    set(saved)
    t:Draw()
    assert(not note:IsShown() and t.linesTop==y)
end
toggle(function() return STANDING.at end, function(v) STANDING.at=v end)
t.chosen="plan:Town run"; t:Draw(); t:Press()
t.chosen="step:3"; t:Draw()
toggle(function() return STEPS[3].at end, function(v) STEPS[3].at=v end)
