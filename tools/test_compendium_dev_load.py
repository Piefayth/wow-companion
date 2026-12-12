"""Re-run the Compendium while its journal is reading and again with a populated page open."""
from pathlib import Path

from harness_compendium import ADDON, FILES, setup


def main():
    lua, _ = setup(1211, plant=True, claims=True, closed=3)
    files = ("Checklist.lua", "Places.lua", "Creatures.lua", "Claims.lua", *FILES[FILES.index("BookFormat.lua"):FILES.index("Provide.lua")])
    lua.execute("""
        C = HarvestChecklist
        BOOKPAGE.shown = true
        BOOKPAGE.scripts.OnShow(BOOKPAGE)
        local clock = debugprofilestop
        debugprofilestop = function() CLOCK=CLOCK+WC.SLICE/4 return CLOCK end
        TICK(0.05)
        debugprofilestop = clock
        assert(C.LoadLog.read and not C.Ready(), "expected a suspended journal read")
        reader = C.LoadLog.read
        harvest = HARVEST_ON
        C.BookFormat.SERVICE.testService = "From a provider"
        function snapshot()
            local u, nav, fx = C.BookUI, C.BookNav, C.BookIndex
            local done, total = C.ReadProgress()
            return {frames=#FRAMES, tabs=#TABS, done=done, total=total, ready=C.Ready() or false,
                    list=C.BookList, preview=C.BookPreview, header=u.header, dock=u.dock, slots=u.slots, cross=u.cross,
                    facts=C.Facts(), book=C.BookStore.book, page=nav:Top(), rows=u.items, scroll=u.vscroll, editor=u.editor.box,
                    claims=fx.claims, generation=C.Claims.Generation(), index=fx.ix, solves=C.BookStore.solves, draws=C.BookUI.draws, readers=#C.BookStore.loading.R,
                    unpack(C.BookStore.loading.R)}
        end
        function check(before, name)
            local after = snapshot()
            after.chartClick = C.BookUI.chartHouse:GetScript("OnClick")
            assert(harvest == HARVEST_ON and reader == C.LoadLog.read, name .. " restarted the journal")
            assert(C.BookFormat.SERVICE.testService == "From a provider")
            for k, v in pairs(before) do assert(v == after[k], name .. " changed " .. k) end
        end
    """)
    for phase in ("reading", "ready"):
        if phase == "ready":
            lua.execute("""
                for i = 1, 4000 do
                    TICK(0.05)
                    if C.LoadLog.read.ended then break end
                end
                assert(C.Ready() and reader.ended and C.BookStore.book.npcs[8])
                C.OpenFrom(nil, "npc:8")
                assert(C.BookNav:Top().place.key == "npc:8")
            """)
        for name in files:
            before = lua.eval("snapshot()")
            if name == "BookTab.lua":
                before["chartClick"] = lua.eval('C.BookUI.chartHouse:GetScript("OnClick")')
            lua.execute((Path(ADDON) / name).read_text(encoding="utf-8"), name=name)
            lua.globals().check(before, name)
    lua.execute("""
        local count, add = 0, C.Book.Add
        local sightings, observe = 0, C.Places.Add
        C.Places.Add = function(...) sightings = sightings + 1 return observe(...) end
        C.Book.Add = function(...) count = count + 1 return add(...) end
        HARVEST_ON({kind="unit", via="plate", npc=990, map=MAP, x=100, y=100})
        assert(count == 1 and sightings == 1 and C.BookStore.book.npcs[990], "a live record must reach each store once")
    """)
    lua.execute("""
        local was = C.Claims.Generation()
        CompendiumEGLink = {npc={}, builds={}}
        assert(C.Claims.Generation() ~= was and not C.BookStore.known())
    """)
    print("Reloaded the Compendium during a journal read and on an open creature page. Live delivery passed.")


if __name__ == "__main__":
    main()
