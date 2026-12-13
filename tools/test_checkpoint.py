"""Compare every persisted reducer value with a chronological replay across random cuts."""
import random
import sys

import harness_compendium as book


BOOT = """
C=HarvestChecklist
S,K,X=C.BookStore,C.Checkpoint,C.BookIndex
function untilDone(done)
    for i=1,20000 do
        if done() then return i-1 end
        TICK(1/60,true)
    end
    error("background did not settle")
end
function finish()
    untilDone(function() return C.LoadLog.read.ended end)
    assert(not C.LoadLog.read.error and not C.LoadLog.jobError)
end
function same(a,b,path)
    if type(a)~="table" or type(b)~="table" then
        assert(a==b or a~=a and b~=b,path.." differs: "..tostring(a).." / "..tostring(b))
        return
    end
    for k,v in K.Each(a) do same(v,b[k],path.."."..k) end
    for k in K.Each(b) do assert(a[k]~=nil,path.." extra field "..k) end
end
function unpackFold(saved)
    local head=K.Decode("head",saved.cut,saved.head)
    local out={scope=head.scope,held=head.held}
    for name,fields in pairs(head.fields) do
        local root=head.scalars[name]
        out[name]=root
        for field in pairs(fields) do
            local address=name.."."..field
            local t={}
            root[field]=t
            for k,blob in pairs(saved.blocks[address]) do
                local value,bytes,seq,line=K.Decode(address,k,blob)
                assert(seq<=saved.cut and line>=1 and bytes>0)
                t[k]=value
            end
        end
    end
    return out
end
function compare(saved)
    local a,b=unpackFold(saved),unpackFold(HarvestChecklistDB.checkpoint)
    same(a,b,"checkpoint")
    same(a.book,S.book,"book")
    same(a.index,X.personal,"index")
    same(a.places,C.Facts(),"places")
    for k,v in pairs(a.ground) do same(v,C.journal[k],k) end
    for _,set in ipairs({b.book.npcs,b.book.objects}) do
        for id,e in pairs(set) do assert(not e.claims and not e.unseen,id) end
    end
end
"""


def plain(value):
    return {k: plain(v) for k, v in value.items()} if hasattr(value, "items") else value


def inputs(seed, plant=False):
    lua, _ = book.setup(seed, plant=plant)
    db = lua.globals().HarvestDB
    return [db.chunks[i+1] for i in range(db.seq)]


def world(seed, chunks, saved=None, manifest=None, start=True):
    lua, _ = book.setup(seed, chunks=chunks, claims=True)
    lua.execute(BOOT)
    g = lua.globals()
    g.HarvestDB.install = "A"
    if saved:
        g.HarvestChecklistDB = lua.table_from(saved, recursive=True)
    if manifest:
        g.HarvestDB.manifest = lua.table_from(manifest, recursive=True)
    if start:
        lua.execute("C.Read() finish()")
    return lua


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
        for map in K.Each(C.Stores().clear) do assert(C.ClearStamp(map)>0) end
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
        untilDone(function() return X.claimsDone end)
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
