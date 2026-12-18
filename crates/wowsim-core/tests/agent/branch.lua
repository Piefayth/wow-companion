local UI = Addon.state.UI
function drawPage()
    local page = win.pages.Chat
    page.title.text = "Branch"
    UI.label = page:CreateFontString()
    UI.icon = page:CreateTexture()
    local row = CreateFrame("Frame", nil, page)
    WC.Kept().row = row
    row.text = row:CreateFontString()
    UI.label.text, row.text.text = "stale", "stale"
end
