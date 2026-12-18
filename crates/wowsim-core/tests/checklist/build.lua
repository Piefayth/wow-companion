BOOKPAGE = CreateFrame("Frame", nil, WELL)
BOOKPAGE.shown = false
BOOKPAGE.host = { head = CreateFrame("Frame", nil, BOOKPAGE) }
SHOWN[#SHOWN + 1] = TABS[1].name
TABS[1].build(BOOKPAGE)
function BOOK_VERB(page, name)
	for _, entry in ipairs(page.pad.menu() or {}) do if entry[1] == name then return entry[2] end end
end
BUILT = true
