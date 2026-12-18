function pad()
    local w = WC.WindowStore.Built()
    return w.pages[w:GetAttribute("tab")].pad
end
function click(b)
    assert(b and b:IsVisible())
    TRIGGER(b,"OnMouseDown","LeftButton")
    TRIGGER(b,"OnClick","LeftButton")
end
function rowTop(b)
    for i=1,b:GetNumPoints() do local pt,_,_,_,y=b:GetPoint(i) if pt=="TOPLEFT" then return y end end error("no top left")
end
function visibleRow(key)
    for b in function(_,prev) return EnumerateFrames(prev) end do
        if b.entry and b.entry.key == key and b:IsVisible() then return b end
    end
    error("Missing row " .. key)
end
function verb(label)
    for b in function(_,prev) return EnumerateFrames(prev) end do
        if b.action and b:IsVisible() and b:GetText() == label then return b end
    end
end
local C = HarvestChecklist
W, P = WowCompanionCompendium, C.BookPlaces
U, R = W.BookUI, W.BookList
function loading() return U.waiting or U.model.waiting or false end
function selection()
    local b = assert(R.paintedSelected())
    assert(b:IsVisible())
    return W.BookNav:Top().place.id, b.entry.key, rowTop(b), R.scroll()
end
function stopCoords(key)
    for i, index in ipairs(R.stops()) do
        if R.items()[index].key == key then
            local s = R.slots()[index]
            return index, s.line, s.col
        end
    end
    error("No row " .. key)
end
function selectedCoords()
    local index = R.stops()[R.selected()]
    local s = index and R.slots()[index]
    return index and R.items()[index].key or nil, s and s.line or 0, s and s.col or 0
end
function guide(mouse)
    local label,key,held=W.BookGuide.label()
    assert(label=="Guide me" and not held,label)
    for _,v in ipairs({"Guide me","Stop guiding"}) do
        if mouse then click(verb(v)) else assert(pad().squareLabel()==v); tap("Square") end
        frames(3)
        if v=="Guide me" then
            assert(WC.Aim.Key("compendium")==key)
            local name,target,active=W.BookGuide.label()
            assert(name=="Stop guiding" and target==key and active==true)
        end
    end
    assert(not WC.Aim.Holds("compendium"))
end
function choose(key)
    local i,y,x=stopCoords(key)
    if WC.Mouse() then click(R.paintedForItem(i)) return end
    for j=1,#R.stops()+10 do
        local k,line,col=selectedCoords()
        if k==key then return end
        if line~=y then tap(line<y and "Down" or "Up")
        elseif col~=x then tap(col<x and "Right" or "Left")
        else break end
    end
    assert(R.selectedItem().key==key,key)
end
function waitFor(fn)
    for i=1,120 do if fn() then return end frames(1) end
    error("Compendium timeout")
end
function settled() waitFor(function() return not loading() end) end
function open(place) WC.Companion.Open("compendium",place) end
function warm() open(P.home());settled();waitFor(function() return HarvestChecklist.BookStore.during.warmed end) end
function step(button,key) tap(button);assert(R.selectedItem().key==key,tostring(R.selectedItem().key).." vs "..key) end
function unchanged(before)
    local after={selection()}
    for i=1,4 do assert(before[i]==after[i],tostring(before[i]).." vs "..tostring(after[i])) end
end
function visit(id)
    local before={selection()}
    tap("Cross");settled()
    assert(W.BookNav:Top().place.id==id,id)
    tap("Back");settled();unchanged(before)
end
function tabs()
    local before={selection()}
    tap("Triangle");assert(WC.Drawer.Open())
    tap("Back");assert(not WC.Drawer.Open());unchanged(before)
    for _,button in ipairs({"TabNext","TabPrev"}) do
        tap(button);assert(not U.page:IsVisible())
        tap(button=="TabNext" and "TabPrev" or "TabNext")
        settled();assert(U.page:IsVisible());unchanged(before)
    end
end
function filter(place,chip)
    open(place);settled()
    local a, b = R.paintedSelected(), R.painted()[R.selected()+1]
    assert(a:IsVisible() and b:IsVisible() and rowTop(a) > rowTop(b))
    local first,second=a.entry.key,b.entry.key
    assert(first~=second)
    step("Down",second);step("Up",first);step("Down",second)
    local before={selection()}
    tap("Right");settled();assert(U.model.chip==chip)
    tap("Left");settled();assert(U.model.chip=="all" and R.selectedItem().key==second)
    return before
end
function expectGuide(target)
    local label,key,held=W.BookGuide.label()
    assert(label=="Guide me" and key==target and held==false,tostring(key))
end
