C = HarvestChecklist
U, L, P, R, PV = WowCompanionCompendium.BookUI, C.BookListModel, C.BookPlaces, WowCompanionCompendium.BookList, WowCompanionCompendium.BookPreview
BOOKPAGE:Show()
U.shift:SetSize(968,612)
PV.frame():SetSize(500,500)
R.scrollFrame():SetHeight(500)
for i=1,100 do TICK(.6) end
for _, r in ipairs(R.items()) do
    if r.key=="home:recent" then recent = r.dest.place end
end
assert(WC.Pages.FromPlace(recent)=="compendium:recent")
assert(L.of({place=recent}).items[1].note:find("Keyboard"))
KB = {}
SimpleControllerKeyboard = {Links=function(kind) return KB.ChatLinks(kind) end}
WC.Use = function(cap) return PROVIDED[cap] end
