"""Exercise cold and revisited panel maps with the Compendium tab closed and its real scheduler."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import harness_compendium as book


def main():
    lua, _ = book.setup(7, plant=True, claims=True)
    for path in (Path(book.CORE) / "Pages.lua", Path(book.CORE) / "MapView.lua", Path(book.ADDON) / "Provide.lua"):
        lua.execute(path.read_text(encoding="utf-8"))
    lua.execute("""
        local C = HarvestChecklist
        local function page(id) return WC.Pages.Resolve("npc:" .. id, {}) end
        local cold = page(7)
        assert(cold.waiting and cold.hasLive, "cold page needs an explicit loading state")
        local function settle(id)
            for frame=0,10000 do
                local p = page(id)
                if not p.waiting then return p,frame end
                TICK(1/60,true)
            end
            error("creature "..id.." remained pending")
        end
        local p,frames = settle(7)
        assert(p.map and #p.map.areas>0 and #p.map.marks==0, "moving creature needs its actual shape")
        local shape = p.map.areas[1].fill
        assert(shape and #shape>0, "prepared shape needs filled geometry")
        local shown = WC.MapView(WINDOW)
        assert(shown:Draw(p.map,260,180))
        while shown.layCo do TICK(1/60,true) end
        assert(shown.shapeFillCount>0, "shape must be painted")
        WC.Pages.Resolve("zone:"..MAP,{})
        local back=page(7)
        assert(not back.waiting and back.map.areas[1].fill==shape, "Back must reuse prepared geometry")
        local stationary = settle(8)
        assert(stationary.map and #stationary.map.marks>0, "stationary creature needs its recorded pin")
        local missing = settle(123456)
        assert(not missing.map, "missing creature got a map")
        local words = false
        for _,line in ipairs(missing.lines) do words = words or line.value=="No location recorded" end
        assert(words, "missing location needs an explanation")
        print("test_creature_map: cold roaming shape in "..frames.." frames, Back ready on frame 0")
    """)


if __name__ == "__main__":
    main()
