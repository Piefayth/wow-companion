Addon.state.UI.label:Show()
assert(not Addon.state.UI.label:IsVisible())
assert(select("#", win.pages.Chat:GetRegions()) == 1 and not win.pages.Chat:GetChildren())
