local W = WowCompanionCompendium
local ui,rows = W.BookUI,W.BookList
local bar = ui.header and ui.header.progress
local shown = bar and bar:IsShown()
local visible,placeholders,positions = {},{},{}
local function visit(frame)
    if not frame:IsShown() then return end
    if frame:GetObjectType()=="FontString" then
        local text = frame:GetText()
        if text and text:match("%S") then
            if #visible<60 then visible[#visible+1]=text end
            local low = text:lower()
            if #placeholders<12 and (low:find("working") or low:find("building") or low:find("reading")) then
                placeholders[#placeholders+1]=text
            end
        end
    else
        for _,child in ipairs({frame:GetChildren()}) do visit(child) end
        for _,region in ipairs({frame:GetRegions()}) do visit(region) end
    end
end
visit(WC.Companion.window())
for i,row in pairs(rows.painted()) do
    if row:IsVisible() then
        positions[#positions+1]={i=i,name=row.name and row.name:GetText() or "",y=row:GetTop()}
    end
end
return {
    bar_shown=shown or false, bar_text=shown and (bar.text and bar.text:GetText() or bar.words) or "",
    ui_waiting=ui.waiting==true, row_ys=positions, visible_texts=visible, placeholder_texts=placeholders,
}
