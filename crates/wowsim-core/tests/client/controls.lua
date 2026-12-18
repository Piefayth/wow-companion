function pad()
    local w = WC.WindowStore.Built()
    return w.pages[w:GetAttribute("tab")].pad
end
function click(b)
    assert(b and b:IsVisible())
    if b.surface and b.surface:IsVisible() then b=b.surface end
    TRIGGER(b,"OnMouseDown","LeftButton")
    b:Click("LeftButton",false)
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
