"""Exercise cold and revisited panel maps with the Compendium tab closed and its real scheduler."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim import compendium as book
from wowsim.compendium import spatial_fixture


def main():
    lua, _ = book.setup(7, plant=True, claims=True)
    spatial_fixture(lua)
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
            CompendiumPlaces = {mine={schema=4,step=4,journal={[install]=cut},maps={[MAP]=PACK_MAP},
                entries={["8:"..MAP]=ENTRY("",1,1)}}}
            local map = settle(8).map
            assert(#map.areas == 0 and #map.marks > 0 and map.place, "vendor lost its standing spot")
            assert(not map.marks[1].other, "Harvest window should win over claimed points")
            assert(not C.BookLayers.peekFused(C.BookStore.catalogue.npcs[8], MAP), "standing window decoded heat")
            local base = C.Fused.Get(8,MAP)
            return C.Fused.MergeLive(base,facts,MAP,C.Map(MAP))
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
        assert(facts.seq == cut+1 and packed("A").outline.n > 1, "new chunk disappeared")
        CompendiumPlaces.mine.entries["900:"..MAP] = ENTRY("",1,1)
        local other = settle(900).map
        assert(#other.areas == 0 and #other.marks == 1 and other.marks[1].other)
        assert(math.abs(other.place.x-55)<0.01 and math.abs(other.place.y-56)<0.01)
        local missing = settle(123456)
        assert(not missing.map, "missing creature got a map")
        local words = false
        for _,line in ipairs(missing.lines) do words = words or line.value=="No location recorded" end
        assert(words, "missing location needs an explanation")
        print("test_creature_map: cold roaming shape in "..frames.." frames, Back ready on frame 0")
    """)


if __name__ == "__main__":
    main()
