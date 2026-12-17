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


PATCH = 'GetBuildInfo = function() return "1.60.1", "71310", "Dec 2 2026", 16001 end'
def formats(seed, chunks):
    """A client patch preserves the fold, its grid sizes and the active session."""
    full = world(seed, chunks)
    full.execute("""
        K = C.Checkpoint
        local function count(t) local n = 0 for _ in K.Keys(t) do n = n + 1 end return n end
        local f = C.Facts()
        assert(count(f.scopes) <= 1 and count(f.rungs) <= 1)
        for k in K.Keys(f.guids) do
            local scope = k:match("^(.-):[^:]+$")
            assert(f.scopes[tonumber(scope) or scope], k)
        end
        for map in K.Keys(C.Stores().whole) do assert(K.Has(C.journal.grids, map), map) end
    """)
    expected = plain(full.globals().HarvestChecklistDB.checkpoint)
    saved = plain(full.globals().HarvestChecklistDB)
    lua = world(seed, chunks, saved, start=False)
    lua.globals().EXPECTED = lua.table_from(expected, recursive=True)
    lua.execute(PATCH + " C.Read() finish()")
    lua.execute("assert(C.LoadLog.read.restored and HarvestChecklistDB.checkpoint.format == 22) compare(EXPECTED)")


# Harvest drops what it is told the checkpoint covers (Journal.lua's H.Covered): each call records
# whether the checkpoint it was told of held a block whose bytes fail their digest
DAMAGED = """
COVERED = {}
Harvest.Covered = function(cut, root)
    local damaged = false
    for name, rows in pairs(HarvestChecklistDB.checkpoint.blocks) do
        for key, blob in pairs(rows) do damaged = damaged or not pcall(K.Decode, name, key, blob) end
    end
    COVERED[#COVERED + 1] = damaged
end
local blocks = HarvestChecklistDB.checkpoint.blocks
local name = DAMAGE
local key, blob = next(blocks[name])
blocks[name][key] = blob:sub(1, -2) .. (blob:sub(-1) == "A" and "B" or "A")
C.Read()
local first = C.LoadLog.read
untilDone(function() return C.LoadLog.read ~= first and C.LoadLog.read.ended end)
assert(first.restored and C.LoadLog.checkpointError == "Rejected " .. name, C.LoadLog.checkpointError)
assert(not VERIFIED or first.phases["checkpoint verify"], "found by the verify before a drop")
assert(#COVERED > 0, "the recovered checkpoint covers the journal")
for _, damaged in ipairs(COVERED) do assert(not damaged, "a damaged checkpoint was said to cover chunks") end
"""


def damaged(seed, chunks, cut):
    """A block damaged on disk, found before Harvest drops a chunk it covers: Harvest is never told the damaged
    checkpoint covers anything, the read begins again from the journal it still holds, and nothing is lost. Once
    restored as it is (the verify finds it, no fold having read it), once beneath a suffix's fold (the written
    checkpoint carries it unread)."""
    full = world(seed, chunks)
    expected = plain(full.globals().HarvestChecklistDB.checkpoint)
    first = world(seed, chunks[:cut])
    for saved, verified in ((plain(full.globals().HarvestChecklistDB), True), (plain(first.globals().HarvestChecklistDB), False)):
        names = sorted(n for n, rows in saved["checkpoint"]["blocks"].items() if rows)
        lua = world(seed, chunks, saved, start=False)
        lua.globals().EXPECTED = lua.table_from(expected, recursive=True)
        lua.globals().DAMAGE = names[seed % len(names)]
        lua.globals().VERIFIED = verified
        lua.execute(DAMAGED + " compare(EXPECTED)")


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
    formats(seed, planted)
    damaged(s, chunks, rnd.randint(1, len(chunks) - 1))
    print("Every field, ground stamp, claim separation, suffix cut and damaged block passed")


if __name__ == "__main__":
    main()
