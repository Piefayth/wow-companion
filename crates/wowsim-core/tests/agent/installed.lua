function drawPage()
    local page = win.pages.Chat
    page.title = page.title or page:CreateFontString()
    page.title.text = "Installed"
    page.title:Show()
end
