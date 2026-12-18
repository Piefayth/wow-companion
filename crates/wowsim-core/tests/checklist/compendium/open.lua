C = HarvestChecklist
W = WowCompanionCompendium
S, X, P, U = C.BookStore, C.BookIndex, C.BookPlaces, W.BookUI
BOOKPAGE:Show()
U.shift:SetSize(968, 612)
W.BookPreview.frame():SetSize(600, 500)
W.BookList.scrollFrame():SetSize(320, 500)
function size(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
function tick() TICK(1 / 60, true) end
