"""Compare every persisted reducer value with a chronological replay across random cuts."""
import random
import sys

from wowsim.compendium import inputs, world
from wowsim.compendium import snapshot as plain


def exercise(seed, chunks, cut):
    full = world(seed, chunks)
    expected = plain(full.globals().HarvestChecklistDB.checkpoint)
    full.execute("compare(HarvestChecklistDB.checkpoint)")
    first = world(seed, chunks[:cut], start=False)
    first.execute("""
        C.Read()
        HARVEST_ON({kind="session",time=NOW,start="reload",character="c1",schema=31},true)
        finish()
        assert(C.Facts().seq==HarvestDB.seq+1)
    """)
    saved = plain(first.globals().HarvestChecklistDB)
    warm = world(seed, chunks[:cut], saved)
    warm.execute("""
        assert(C.LoadLog.read.restored==HarvestDB.seq and not C.LoadLog.read.kept)
        compare(HarvestChecklistDB.checkpoint)
        for map in K.Keys(C.Stores().clear) do assert(C.ClearStamp(map)>0) end
    """)
    later = world(seed, chunks, saved)
    assert later.eval("C.LoadLog.read.restored") == cut
    later.globals().EXPECTED = later.table_from(expected, recursive=True)
    later.execute("""
        compare(EXPECTED)
        for _,kind in ipairs({"npc","object"}) do
            for _,id in ipairs(C.Claims.Ids(kind)) do
                local e=S.entry(kind,id)
                assert(S.entryOf(kind..":"..id)==e)
                if e then
                    X.answersOf(e)
                    for map in pairs(e.maps) do S.placeOf(e,map) end
                end
            end
        end
        untilDone(function() return S.claimsReady() end)
        S.sliceEnd=math.huge
        S.solve()
        for npc,e in pairs(S.catalogue.npcs) do
            for map in pairs(e.maps) do
                local m=C.Map(map)
                if m then C.Places.Occupancy(C.Facts(),map,m,npc) end
            end
        end
        compare(EXPECTED)
    """)


def main():
    runs = int(sys.argv[1]) if len(sys.argv)>1 else 6
    seed = int(sys.argv[2]) if len(sys.argv)>2 else random.randrange(1 << 30)
    print(f"test_checkpoint: {runs} runs, seed {seed}", flush=True)
    rnd = random.Random(seed)
    for i in range(runs):
        while True:
            s = rnd.randrange(1 << 30)
            chunks = inputs(s)
            if len(chunks)>1:
                break
        exercise(s, chunks, rnd.randint(1,len(chunks)-1))
    planted = inputs(seed, True)
    exercise(seed, planted+[planted[0].splitlines()[0]], len(planted))
    print("Every field, ground stamp, claim separation and suffix cut passed")


if __name__ == "__main__":
    main()
