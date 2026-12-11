"""Re-run the Compendium while its journal is reading and again with a populated page open."""
from pathlib import Path

from harness_compendium import ADDON, setup


def main():
    lua, _ = setup(1211, plant=True, claims=True, closed=3)
    files = ("Places.lua", "Checklist.lua", "BookFind.lua", "BookMarket.lua", "BookModels.lua",
             "BookMap.lua", "BookGuide.lua", "BookTab.lua")
    lua.execute("""
        C = HarvestChecklist
        BOOKPAGE.shown = true
        BOOKPAGE.scripts.OnShow(BOOKPAGE)
        TICK(0.05)
        assert(C.LoadLog.read and not C.Ready(), "expected a suspended journal read")
        reader = C.LoadLog.read
        harvest = HARVEST_ON
        C.BookState.SERVICE.testService = "From a provider"
        function snapshot()
            local u, nav, fx = C.BookUI, C.BookNav, C.BookFind
            local done, total = C.ReadProgress()
            return {frames=#FRAMES, tabs=#TABS, done=done, total=total, ready=C.Ready() or false,
                    book=C.BookFacts(), page=nav:Top(), rows=u.items, scroll=u.vscroll, editor=fx.box,
                    index=fx.ix, solves=C.BookSolves, draws=C.BookDraws, readers=#C.BookReaders,
                    unpack(C.BookReaders)}
        end
        function check(before, name)
            local after = snapshot()
            assert(harvest == HARVEST_ON and reader == C.LoadLog.read, name .. " restarted the journal")
            assert(C.BookM.SERVICE == C.BookState.SERVICE and C.BookM.SERVICE.testService == "From a provider")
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
                assert(C.Ready() and reader.ended and C.BookFacts().npcs[8])
                C.OpenFrom(nil, "npc:8")
                assert(C.BookNav:Top().place.key == "npc:8")
            """)
        for name in files:
            before = lua.eval("snapshot()")
            lua.execute((Path(ADDON) / name).read_text(encoding="utf-8"), name=name)
            lua.globals().check(before, name)
    lua.execute("""
        local count, add = 0, C.Book.Add
        C.Book.Add = function(...) count = count + 1 return add(...) end
        HARVEST_ON({kind="unit", via="plate", npc=990, map=MAP, x=100, y=100})
        assert(count == 1 and C.BookFacts().npcs[990], "a live record must reach the kept book once")
    """)
    print("Reloaded the Compendium during a journal read and on an open creature page. Live delivery passed.")


if __name__ == "__main__":
    main()
