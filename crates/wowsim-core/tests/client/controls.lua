function pad()
    local w = WC.WindowStore.Built()
    return w.pages[w:GetAttribute("tab")].pad
end
function click(b)
    assert(b and b:IsVisible())
    MOUSE_EVENT(b, "OnMouseDown")
    MOUSE_EVENT(b, "OnClick")
end
function rowTop(b)
    return assert(select(5, b:GetPointByName("TOPLEFT")))
end
function visibleRow(key)
    for _, b in ipairs(FRAMES) do
        if b.entry and b.entry.key == key and b:IsVisible() then return b end
    end
    error("Missing row " .. key)
end
function verb(label)
    for _, b in ipairs(FRAMES) do
        if b.action and b:IsVisible() and b:GetText() == label then return b end
    end
end
