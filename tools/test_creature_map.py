"""Exercise cold and revisited panel maps with the Compendium tab closed and its real scheduler."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import harness_compendium as book
from test_places_pack import _fixture


def main():
    lua, _ = book.setup(7, plant=True, claims=True)
    _fixture(lua)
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
        local facts = C.Facts()
        local cut = HarvestDB.seq
        assert(facts.install == "A" and facts.seq == cut)
        local function packed(install)
            CompendiumPlaces = {mine={schema=3,step=4,journal={[install]=cut},kernels={home=DELTA},
                entries={["8:"..MAP]=ENTRY("1,0,1,calm,0,1,0","f=1","","1:1=f")}}}
            return settle(8).map.areas[1].fused
        end
        assert(not packed("A").merged, "packed evidence counted again")
        assert(packed("B").merged, "another installation suppressed our journal")
        local before = NOW
        NOW = facts.sights[8][MAP].last
        HARVEST_ON({kind="session",time=NOW,install="A",schema=30,start="chunk"})
        HARVEST_ON({kind="vendor",npc=8,map=MAP,x=500,y=500})
        NOW = before
        -- A direct page can finish before checkpoint writing hands off the live tail.
        while not C.LoadLog.read.ended do TICK(1/60,true) end
        assert(facts.seq == cut+1 and packed("A").liveAdded == 1, "new chunk disappeared")
        local missing = settle(123456)
        assert(not missing.map, "missing creature got a map")
        local words = false
        for _,line in ipairs(missing.lines) do words = words or line.value=="No location recorded" end
        assert(words, "missing location needs an explanation")
        print("test_creature_map: cold roaming shape in "..frames.." frames, Back ready on frame 0")
    """)


if __name__ == "__main__":
    main()
