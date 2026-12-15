"""Open the current zone and follow keyboard history through Recent and item detail."""
from pathlib import Path

from wowsim.compendium import CORE, setup


def main():
    lua, _ = setup(17, plant=True)
    core = Path(CORE)
    lua.execute((core / "Pages.lua").read_bytes())
    lua.execute((core.parent / "Harvest_Checklist/Provide.lua").read_bytes())
    lua.execute("""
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
    """)
    lua.execute((core.parent / "SimpleController_Keyboard/ChatLinks.lua").read_bytes(), "Keyboard", lua.globals().KB)
    lua.execute((core / "Providers/ChatLinks.lua").read_bytes())
    lua.execute("""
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
    """)
    lua.execute("""
        local function bookSet() local pl = WowCompanionCompendium.BookNav:Top().place return pl.set or pl.kind end
        local doors = {}
        for _, r in ipairs(R.items()) do
            if r.dest then doors[#doors+1] = r end
        end
        for i, name in ipairs({"Test Zone","Session","Browse","Recent"}) do
            assert(doors[i].name==name, doors[i].name)
        end
        U.cross.Plain(doors[1])
        assert(WowCompanionCompendium.BookNav:Top().place.id=="list:zone:"..MAP)
        U.pop()
        assert(bookSet()=="home")
    """)
    print("Recent: keyboard history, variants, preview, mouse, open and back, and current zone passed.")


if __name__ == "__main__":
    main()
