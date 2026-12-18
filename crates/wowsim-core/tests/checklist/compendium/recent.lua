local frame = FRAMES[#FRAMES]
local function post(text, who)
    frame:GetScript("OnEvent")(frame,"CHAT_MSG_GUILD",text,who)
end
assert(L.of({place=recent}).items[2].note:find("No item"))
local a = "|cff00ff00|Hitem:42::::::1|h[First]|h|r"
local b = "|cff00ff00|Hitem:42::::::2|h[Second]|h|r"
post(a, "One")
post(b, "Two")
post(a, "Three")
post("|cff00ff00|Hquest:4|h[Quest]|h|r","Four")
local ready = false
WC.Style.ItemTip = function(link)
    if not ready then return {} end
    local name = link:find("42::::::1") and "First" or "Second"
    return {{left=name}}
end
U.push(recent)
assert(U.model.count==2 and #R.stops()==2)
local first, second = R.items()[R.stops()[1]], R.items()[R.stops()[2]]
assert(first.name=="First" and first.right=="Three" and first.key~=second.key)
assert(WC.Row.Address(second)=="item:42::::::2" and C.BookFormat.askedItems[42])
local page = assert(WC.Pages.Resolve("compendium:recent"))
assert(page.title=="Recent" and WC.Row.Address(page.items[2])=="item:42::::::2")
ready = true
WowCompanionCompendium.BookList.choose(2)
assert(PV.recordTip().left[1]:GetText()=="Second")
local row = R.painted()[2]
function GameTooltip:SetHyperlink(link) self.link = link end
WowCompanionCompendium.BookList.rowTip(row)
assert(GameTooltip.link==b)
local inserted
WC.ChatLink=function(link) inserted=link return true end
row:GetScript("OnClick")(row,"LeftButton")
assert(inserted==b)
post(b, "Five")
WowCompanionCompendium.BookRedraw()
assert(R.items()[R.stops()[2]].name=="Second")
U.cross.Plain(R.items()[R.stops()[2]])
local function bookSet() local pl = WowCompanionCompendium.BookNav:Top().place return pl.set or pl.kind end
assert(bookSet()=="thing" and P.name(WowCompanionCompendium.BookNav:Top().place)=="Second")
assert(U.model.items[2].tip[1].left=="Second")
U.pop()
assert(bookSet()=="recent" and R.items()[R.stops()[1]].right=="Five")
U.pop()
assert(bookSet()=="home")
