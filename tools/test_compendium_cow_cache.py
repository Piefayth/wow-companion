"""Guarded reload, pressure, cut isolation and spatial equivalence gates."""
from pathlib import Path
import work_budget
from wowsim.blizzard_shared import work_fixture
from wowsim.compendium import snapshot as plain
from wowsim.client import DEFAULT_ADDON_ROOT
from wowsim.compendium import ADDON, OPEN, inputs, literal, spatial_fixture, world

SEED = 71346
TRUST = """
function commit()
    local d=HarvestDB
    local m=d.manifest or {install=d.install,generation="original",cut=0,bytes=0,roots={}}
    for i=m.cut+1,d.seq do
        local s=d.chunks[i]
        Harvest.Model.Commit(m,i,#s,Harvest.Model.Digest(s))
    end
    d.manifest=m
end
commit()
"""
TRAP = """
local chunks=HarvestDB.chunks
HarvestDB.chunks=setmetatable({},{__index=function(_,i)
    assert(i>OLD,"read an old chunk "..i)
    RAW=RAW+1
    return chunks[i]
end})
RAW=0
"""
DETAIL = """
function detail(id,map)
    local e=S.entry("npc",id)
    assert(e and e.personal,id)
    local p,busy=S.placeOf(e,map)
    local frames=0
    while busy do
        frames=frames+1
        assert(frames<2000,id)
        TICK(1/60,true)
        p,busy=S.placeOf(e,map)
    end
    return p, frames
end
function settle()
    untilDone(function() return S.claimsReady() and X.built and not next(S.jobs) end)
    assert(not C.LoadLog.jobError and not C.LoadLog.placeError)
end
function destinations()
    settle()
    local result={}
    local all={npcs={},objects={}}
    X.each(function(e)
        local side=e.npc and all.npcs or all.objects
        side[e.npc or e.object]=e
    end,function() end)
    for kind,set in pairs(all) do
        local entities={}
        result[kind]=entities
        for id,e in pairs(set) do
            local rows
            untilDone(function()
                rows=S.locations(e)
                for _,r in ipairs(rows) do
                    if r.pending then return false end
                    if r.placed and not S.tiersFor(e,r.map,r.placed,"map") then return false end
                end
                return true
            end)
            local out={}
            entities[id]=out
            for i,r in ipairs(rows) do
                local p=r.placed or {}
                local areas={}
                for k,a in ipairs(p.areas or {}) do areas[k]=a.shape and a.shape.rows or false end
                out[i]={map=r.map,rank=r.rank,source=p.source,claimed=p.claimed,conflict=p.conflict,
                    spots=p.spots,areas=areas,moved=p.moved,tiers=p.tiers,sure=p.sure and p.sure.rows,
                    weak=p.weak and p.weak.rows,apart=p.apart and p.apart.rows}
            end
        end
    end
    settle()
    return result
end
"""


def writer():
    lua = world(SEED, [], start=False)
    lua.execute("""
        local h=Harvest
        h.State=function() return {} end
        h.Frame=function() journalFrame=CreateFrame("Frame") return journalFrame end
        h.Tell=function() end
        h.Instance=function() return {type="none"} end
        h.Company=function() return {} end
        h.Professions=function() end
        h.HarvestRank=function() end
        h.TakeCounts=function() return {} end
        h.ResetSession=function() end
        h.SetReady=function() end
        h.Read=function(_,v) return v end
        C_CVar.GetCVar=function() return "1" end
        UnitRace=function() end
        UnitClass=function() end
        UnitLevel=function() return 1 end
        UnitFactionGroup=function() return "Horde" end
        GetLocale=function() return "enUS" end
        C_GameRules={GetForeverExperiencePreset=function() end,GetCurrentGameModeRecordID=function() end}
    """)
    path = Path(__file__).resolve().parents[1] / "addon/Harvest/Journal.lua"
    lua.execute(path.read_text(encoding="utf-8"))
    lua.execute("""
        local h,d,fire=Harvest,HarvestDB,journalFrame.scripts.OnEvent
        fire(nil,"ADDON_LOADED","Harvest")
        fire(nil,"PLAYER_ENTERING_WORLD",true)
        local p,job={kind="at",map=7,x=400,y=500},{}
        assert(h.Write(p,job))
        h.Write({kind="kill",npc=9,map=7})
        h.Fixed(20,0.1,nil,job)
        assert(p.z==20 and p.ze==0.1)
        fire(nil,"CVAR_UPDATE","nameplateShowAll")
        h.Write({kind="kill",npc=8,map=7})
        fire(nil,"PLAYER_LOGOUT")
        assert(d.seq==2)
        local m={roots={},bytes=0}
        for i=1,d.seq do
            local text=d.chunks[i]
            h.Model.Commit(m,i,#text,h.Model.Digest(text))
            assert(m.roots[i]==d.manifest.roots[i])
        end
        assert(m.bytes==d.manifest.bytes and m.root==d.manifest.root)
        -- H.Covered drops what a checkpoint covers; with a copier declared, only what it has taken
        local roots=d.manifest.roots
        h.Covered(1,roots[2])
        assert(d.chunks[1],"a root other than the cut's covers nothing")
        h.Covered(1,roots[1])
        assert(not d.chunks[1] and d.chunks[2] and roots[1] and roots[2],"no copier: covered is dropped")
        h.Copied()
        h.Covered(2,roots[2])
        assert(d.chunks[2],"a declared copier has taken nothing yet")
        h.Copied("another install",d.manifest.generation,2,roots[2])
        h.Copied(d.install,"old",2,roots[2])
        h.Copied(d.install,d.manifest.generation,2,roots[1])
        assert(d.chunks[2],"another install's copies prove nothing")
        h.Copied(d.install,d.manifest.generation,2,roots[2])
        assert(not d.chunks[2] and not d.manifest.roots[1] and d.manifest.roots[2]==d.manifest.root,"taken and covered: dropped, its root kept")
        local first=d.manifest
        d.seq,d.chunks[2]=1,nil
        fire(nil,"ADDON_LOADED","Harvest")
        assert(d.manifest.generation~=first.generation and d.manifest.cut==0)
        local second=d.manifest
        h.ReplaceChunks({},0)
        assert(d.manifest.generation~=second.generation)
    """)


def budget(lua):
    return lua.execute("""
        local distinct,bytes,constants={},0,0
        local function count(v)
            if type(v)=="table" then
                bytes=bytes+2
                for k,x in pairs(v) do bytes=bytes+10 count(k) count(x) end
            else
                if not distinct[v] then distinct[v]=true constants=constants+1 end
                bytes=bytes+#tostring(v)+2
            end
        end
        count(HarvestChecklistDB)
        assert(constants<131072 and bytes<32000000)
        return constants,bytes
    """)


def traversal():
    lua = world(SEED, ["x" * 16384], start=False)
    lua.execute("""
        local progress,hashes={},0
        K.Source(1,HarvestDB.chunks,"A",nil,nil,function()
            assert(progress.total==1 and progress.done>0 and progress.done<=1)
            if progress.done<1 then hashes=hashes+1 end
        end,progress)
        assert(hashes==3)
        local function step(tx)
            return coroutine.wrap(K.Freeze(tx,{roots={1},bytes=1,generation=1},1,"A"))
        end
        local root={vals={}}
        local tx=K.Open({book=root})
        tx.seq,tx.line=1,1
        for i=1,100 do root.vals[i]=i end
        tx.line=nil
        local saved=step(tx)(function() end,{blocks=0})
        local head=K.Decode("head",1,saved.head)
        local unpacked,unpack=0,C.Game.Unpack
        C.Game.Unpack=function(...) unpacked=unpacked+1 return unpack(...) end
        local function exercise(base)
            local r={vals={}}
            local t=K.Open({book=r},base,base and head)
            local n=0
            for k,v in K.Keys(r.vals) do assert(v==nil) n=n+1 end
            assert(n==(base and 100 or 0) and unpacked==0)
            t.seq,t.line=1,1
            for i=1,5 do r.vals[10000+7*i]=i end
            t.line=nil
            local run,readers=step(t),{}
            local function pause() coroutine.yield() end
            local out=run(pause,{blocks=0})
            while not out do
                local it=K.Each(r.vals)
                local k,v=it()
                readers[#readers+1]={it=it,seen={[k]=v}}
                if #readers==2 then
                    t.live=true
                    for i=1,32 do r.vals[20000+i]=i end
                    t.live=nil
                end
                out=run()
            end
            assert(not out.blocks["book.vals"][20001] and r.vals[20001]==1)
            for start,reader in ipairs(readers) do
                local seen=reader.seen
                for k,v in reader.it do assert(not seen[k]) seen[k]=v end
                for i=1,5 do assert(seen[10000+7*i]==i) end
                if base then for i=1,100 do assert(seen[i]==i) end end
                for i=1,32 do assert(seen[20000+i]==(start>2 and i or nil)) end
            end
        end
        exercise(saved)
        unpacked=0
        exercise()
        local ticks=0
        local function pause() ticks=ticks+1 end
        local parts={}
        for i=1,5000 do parts[i]=tostring(i) end
        local data=table.concat(parts,",")
        local blob=K.Encode("v",1,data,1,1,pause)
        local encoded=ticks
        assert(encoded>1 and K.Decode("v",1,blob,pause)==data and ticks==2*encoded)
    """)


def _warm_restore(chunks, sv, addon_root):
    lua = world(SEED, chunks, start=False, addon_root=addon_root)
    lua.execute(sv)
    work_budget.install_clock(lua)
    lua.execute(DETAIL+"OLD=HarvestDB.seq\n"+TRAP)
    metrics = lua.execute("""
        local reads, writes = 0, 0
        local unpack, pack = C.Game.Unpack, C.Game.Pack
        C.Game.Unpack = function(...) reads = reads + 1 return unpack(...) end
        C.Game.Pack = function() writes = writes + 1 error("warm write") end
        local step, peak, emptyYields = TICK, 0, 0
        TICK = function(...)
            local r0, s0, w0 = reads, WC.WorkStats.steps, WORK_INSTRUCTIONS()
            step(...)
            peak = math.max(peak, WORK_INSTRUCTIONS() - w0)
            if not C.Ready() and reads == r0 and WC.WorkStats.steps == s0 then
                emptyYields = emptyYields + 1
            end
        end
        local w0 = WORK_INSTRUCTIONS()
        C.journal.login.scripts.OnEvent(C.journal.login, "PLAYER_ENTERING_WORLD")
        local frames = untilDone(C.Ready)
        local readyWork = WORK_INSTRUCTIONS() - w0
        local e = S.entry("npc", 7)
        assert(e and e.personal and e.maps[7])
        assert(reads < 10, reads)
        for _, j in pairs(S.jobs) do assert(not j.place) end
        local p, n = detail(7, 7)
        local totalWork = WORK_INSTRUCTIONS() - w0
        assert(p and p.moved and not p.tiers and not S.stale["7:7"])
        assert(not C.LoadLog.read.kept and C.LoadLog.read.restored == OLD)
        assert(S.solves == 0 and RAW == 0 and writes == 0)
        assert(frames + n <= 6, table.concat({frames, n, reads}, ","))
        assert(emptyYields == 0, "empty yields before warm ready: " .. tostring(emptyYields))
        TICK = step
        C.Game.Unpack, C.Game.Pack = unpack, pack
        return {
            warm_frames = frames,
            warm_detail_frames = n,
            warm_reads = reads,
            warm_peak_frame = peak,
            warm_ready_work = readyWork,
            warm_total_work = totalWork,
        }
    """)
    return lua, {k: int(v) for k, v in metrics.items()}


# The cold read a tree's warm load restores: each tree measures its own checkpoint, whose format is its own.
def _warm_cold(chunks, addon_root=DEFAULT_ADDON_ROOT):
    cold = world(SEED, chunks, start=False, addon_root=addon_root)
    cold.execute(TRUST + DETAIL + """
        C.Read()
        finish()
        local _,_,write=C.ReadProgress()
        assert(write.ended and write.done==write.total and write.total>write.blocks)
        assert(detail(7,7).moved)
        detail(2,7)
        S.places["123:7"]=false
        S.keep("123:7","base")
        settle()
        assert(HarvestChecklistDB.later.places["7:7"].base)
        assert(not HarvestChecklistDB.later.places["7:7"].tiers)
    """)
    saved = plain(cold.globals().HarvestChecklistDB)
    manifest = plain(cold.globals().HarvestDB.manifest)
    sv = "HarvestChecklistDB="+literal(saved)+"\nHarvestDB.manifest="+literal(manifest)
    return cold, saved, manifest, sv


def warm(chunks):
    cold, saved, manifest, _ = _warm_cold(chunks)
    print("Cold blocks", cold.eval("C.LoadLog.read.kept.blocks"), "SV constants and byte bound", budget(cold))
    print("Checklist serialized bytes", len(literal(saved).encode()))
    lua, _ = work_budget.compare_to_base(
        "compendium_cow_warm",
        lambda addon: _warm_restore(chunks, _warm_cold(chunks, addon)[3], addon),
        lambda result: result[1], fixture=(work_fixture(), chunks)
    )
    lua.execute("""
        local p=S.places["7:7"]
        local base=HarvestChecklistDB.later.places["7:7"].base
        assert(p.moved and not p.movers and p.tiers==nil)
        S.tiersFor(S.entry("npc",7),7,p,"map")
        untilDone(function() return p.tiers~=nil and not S.pending("keep:tiers:7:7") end)
        local row=HarvestChecklistDB.later.places["7:7"]
        assert(row.tiers and row.base==base and S.places["7:7"]==p and not S.stale["7:7"])
        S.extentFor({e=S.entry("npc",7),map=7},p,"map")
        untilDone(function() return row.extent end)
        assert(row.base==base)
        assert(S.observations(200).vendors[8] and X.forQuest(5)[1].npc==2)
        assert(X.forService("bank")[1].npc==2 and X.forMap(77)[1].npc==9)
        assert(S.checkpoint.read({npc=123},7,"123:7")==false)
        settle()
        assert(S.solves==0)
    """)
    lua.globals().EXPECTED=lua.table_from(plain(cold.eval("destinations()")),recursive=True)
    lua.execute('same(EXPECTED,destinations(),"sorted destinations")')
    return saved,manifest


def suffix(chunks,saved,m):
    more = chunks+[chunks[0].splitlines()[0].replace("character=c1","character=c2").replace("time=1000","time=9000")]
    lua = world(SEED, more, saved, m, start=False)
    lua.execute(TRUST+"""
        OLD=HarvestDB.seq-1
        local M=Harvest.Model
        local function add(r) more=more.."\\n"..M.Line(r,1) end
        more=HarvestDB.chunks[HarvestDB.seq]
        add({kind="kill",npc=8,map=77,x=500,y=500})
        add({kind="recipes",rows={{spell=112233}}})
        HarvestDB.chunks[HarvestDB.seq]=more
        HarvestDB.manifest=nil
        commit()
    """)
    more[-1] = lua.globals().more
    full = world(SEED, more)
    lua.globals().EXPECTED = lua.table_from(plain(full.globals().HarvestChecklistDB.checkpoint), recursive=True)
    lua.execute(TRAP+"""
        local old=HarvestChecklistDB.checkpoint
        local froze=K.Freeze
        local writes=0
        local encode=K.Encode
        K.Encode=function(...)
            writes=writes+1
            return encode(...)
        end
        K.Freeze=function(...)
            local write=froze(...)
            return function(...)
                coroutine.yield()
                assert(C.Ready() and not C.journal.pending)
                assert(HarvestChecklistDB.checkpoint==old)
                local n=S.book.npcs[8].kills
                HARVEST_ON({kind="session",time=NOW,start="reload",character="c1",schema=31})
                HARVEST_ON({kind="kill",npc=8,map=7})
                assert(S.book.npcs[8].kills==n+1,"live write stalled")
                return write(...)
            end
        end
        C.Read()
        finish()
        local db=HarvestChecklistDB.checkpoint
        same(unpackFold(EXPECTED),unpackFold(db),"frozen")
        assert(RAW==1 and C.LoadLog.read.restored==OLD)
        assert(S.book.recipes.c2[112233] and not (S.book.recipes.c1 or {})[112233])
        local changed=0
        for name,t in pairs(db.blocks) do
            for key,blob in pairs(t) do
                local was=old.blocks[name] and old.blocks[name][key]
                if was~=blob then
                    changed=changed+1
                    local value,_,seq=K.Decode(name,key,blob)
                    assert(seq==OLD+1)
                    if was then
                        local prior=K.Decode(name,key,was)
                        assert(not pcall(same,prior,value,"old"),"unchanged "..name)
                    end
                end
            end
        end
        assert(changed==C.LoadLog.read.kept.blocks and writes==changed+1)
        assert(old.blocks["places.lives"]==db.blocks["places.lives"])
        print("Suffix",RAW,"chunk",changed,"changed blocks, one head, concurrent kill")
    """)


def failures(chunks,saved,manifest):
    for broken in ("db.format=14", "db.format=15", "db.format=17", "db.format=18", "db.format=20", "db.head='broken'", "db.blocks['places.rev']=nil",
                   "local h=K.Decode('head',db.cut,db.head) h.fields.book.flights=nil "
                   "db.head=K.Encode('head',db.cut,h,db.cut,0)",
                   "db.root=db.root+1", "db.cut=db.cut+1", "db.install='other'", "db.format=21",
                   "HarvestDB.manifest.generation='replacement'"):
        lua = world(SEED,chunks,saved,manifest,start=False)
        lua.execute("local db=HarvestChecklistDB.checkpoint; "+broken+"""
            C.Read() finish()
            assert(not C.LoadLog.read.restored and C.Ready())
            compare(HarvestChecklistDB.checkpoint)
        """)
    altered = [chunks[0].replace("character=c1","character=c2")]+chunks[1:]
    assert altered!=chunks and len(altered[0])==len(chunks[0])
    lua = world(SEED,altered,saved)
    lua.execute("assert(not C.LoadLog.read.restored and C.Ready())")
    lua = world(SEED,chunks,saved,manifest,start=False)
    lua.execute("""
        local rows=HarvestChecklistDB.checkpoint.blocks["book.npcs"]
        rows[7]=rows[7]:sub(1,-2).."!"
        C.Read()
        -- found by the verify before Harvest is told the checkpoint covers its chunks (Checkpoint.lua's K.Verify)
        local first=C.LoadLog.read
        untilDone(function() return C.LoadLog.read~=first and C.Ready() and C.LoadLog.read.ended end)
        assert(not first.ended and first.phases["checkpoint verify"])
        assert(C.LoadLog.checkpointError and not C.LoadLog.read.restored and S.book.npcs[7])
        compare(HarvestChecklistDB.checkpoint)
    """)
    # Sharded block corruption triggers clean rejection & recovery, and LRU eviction re-reads POPPED keys.
    lua = world(SEED,chunks,saved,manifest,start=False)
    lua.execute("""
        local rows=HarvestChecklistDB.checkpoint.blocks["places.stretches"]
        local b=next(rows)
        assert(type(b)=="number", "places.stretches must use integer shard keys")
        rows[b]=rows[b]:sub(1,-2).."!"
        C.Read()
        local first=C.LoadLog.read
        untilDone(C.Ready)
        if C.LoadLog.read==first then
            local anyKey=K.Keys(C.Facts().stretches)()
            assert(not anyKey or not C.Facts().stretches[anyKey] or not C.Ready())
        end
        untilDone(function() return C.Ready() and C.LoadLog.read.ended end)
        assert(first.restored and C.LoadLog.checkpointError=="Rejected places.stretches" and not C.LoadLog.read.restored)
        compare(HarvestChecklistDB.checkpoint)
    """)
    lua = world(SEED,chunks,saved,manifest)
    lua.execute("""
        local f=C.Facts()
        local k=K.Keys(f.stretches)()
        assert(k, "expected a sharded stretch key")
        local first=f.stretches[k]
        assert(type(first)=="table")
        -- Force eviction + GC so bucket[k] == POPPED path re-decodes cleanly,
        -- and the block hashed at its first decode is never hashed again.
        local digest,hashed=C.Sources.Digest,0
        C.Sources.Digest=function(text,sum,pause)
            if sum then hashed=hashed+1 end
            return digest(text,sum,pause)
        end
        local prev=K.BUDGET
        K.BUDGET=0
        local _=K.Has(f.stretches, k)
        first=nil
        collectgarbage("collect")
        K.BUDGET=prev
        local again=f.stretches[k]
        assert(type(again)=="table")
        assert(hashed==0, "a re-decoded block was hashed again")
        C.Sources.Digest=digest
    """)
    lua = world(SEED,chunks+[chunks[0].splitlines()[0]],saved,manifest,start=False)
    lua.execute(TRUST+"""
        local previous,freeze=HarvestChecklistDB.checkpoint,K.Freeze
        K.Freeze=function(...)
            local write=freeze(...)
            return function(...)
                coroutine.yield()
                HarvestDB.manifest={generation="new",roots={},cut=0,bytes=0}
                return write(...)
            end
        end
        C.Read() finish()
        assert(HarvestChecklistDB.checkpoint==previous and not C.LoadLog.read.kept.ended)
    """)
    lua = world(SEED,chunks+[chunks[0].splitlines()[0]],saved,manifest,start=False)
    lua.execute(TRUST+"""
        local last=HarvestChecklistDB.checkpoint
        C.Game.Pack=function() return nil end
        local problems=0
        WC.Problem=function() problems=problems+1 end
        C.Read() finish()
        assert(C.Ready() and C.LoadLog.read.kept.error and problems==1)
        assert(last==HarvestChecklistDB.checkpoint and not C.journal.pending)
    """)


DAMAGE = """
function copy(v)
    if type(v)~="table" then return v end
    local out={}
    for k,x in pairs(v) do out[k]=copy(x) end
    return out
end
-- Each damage keeps the block's digest and still unpacks: only its hash rejects it.
DAMAGES={
    swapped=function(rows,key)
        local other
        for k in pairs(rows) do if k~=key and rows[k]~=rows[key] then other=k break end end
        rows[key],rows[other]=rows[other],rows[key]
    end,
    payload=function(rows,key,name)
        local value,_,seq,line=K.Decode(name,key,rows[key])
        value.damaged=true
        rows[key]=rows[key]:match("^(%d+):")..":"..seq..":"..line..":"..C.Game.Pack(value)
    end,
    seq=function(rows,key)
        local digest,seq,rest=rows[key]:match("^(%d+):(%d+):(.+)$")
        assert(tonumber(seq)>0)
        rows[key]=digest..":"..(seq-1)..":"..rest
    end,
}
function rejected(name,read)
    local first=C.LoadLog.read
    untilDone(C.Ready)
    if C.LoadLog.read==first then assert(read()==nil and not C.Ready(),"damaged "..name.." accepted") end
    assert(first.restored)
    untilDone(function() return C.Ready() and C.LoadLog.read.ended end)
    assert(C.LoadLog.checkpointError=="Rejected "..name and not C.LoadLog.read.restored)
end
"""


def damage(chunks,saved,manifest):
    # An archive is trusted no more than a save: each planted damage is caught by its hash, and the
    # recovery that rejects the archive folds the journal instead.
    for kind in ("swapped","payload","seq"):
        lua = world(SEED,chunks,None,manifest,start=False)
        lua.globals().ORIGINAL = lua.table_from(saved["checkpoint"],recursive=True)
        lua.execute(DAMAGE+"""
            HarvestArchiveDB=copy(ORIGINAL)
            DAMAGES[...](HarvestArchiveDB.blocks["book.npcs"],7,"book.npcs")
            C.Read()
            local first=C.LoadLog.read
            rejected("book.npcs",function() return S.book.npcs[7] end)
            assert(first.restoredFrom=="archive")
            compare(ORIGINAL)
        """,kind)
    # An archive that failed selection grants a save block equal to it nothing.
    lua = world(SEED,chunks+[chunks[0].splitlines()[0]],saved,manifest,start=False)
    lua.execute(TRUST+DAMAGE+"""
        local cp=HarvestChecklistDB.checkpoint
        DAMAGES.swapped(cp.blocks["book.npcs"],7)
        HarvestArchiveDB=copy(cp)
        HarvestArchiveDB.format=21
        C.Read()
        rejected("book.npcs",function() return S.book.npcs[7] end)
    """)
    # A damaged block first read by the checkpoint's writer (sharded or unsharded, saved or archive)
    # goes through the same reject-and-recover path as any other read.
    for kind in ("swapped", "payload", "seq"):
        lua = world(SEED,chunks+[chunks[0].splitlines()[0]],saved,manifest,start=False)
        lua.execute(TRUST+DAMAGE+"""
            local kind = ...
            local text,cp=HarvestDB.chunks[HarvestDB.seq],HarvestChecklistDB.checkpoint
            -- a session that is no login or reload keeps the checkpoint's scope
            local scope=assert(K.Decode("head",cp.cut,cp.head).scope)
            local name="places.guids"
            local rows=cp.blocks[name]
            local life=1
            while not rows[K.ShardOf(name,scope..":"..life)] do life=life+1 end
            HarvestDB.chunks[HarvestDB.seq]=text.."\\n"..Harvest.Model.Line({kind="life",life=life,npc=7,guid="Creature-0-1-1-1-7-00000000FF"},1)
            HarvestDB.manifest=nil
            commit()
            local damaged_key=K.ShardOf(name,scope..":"..life)
            DAMAGES[kind](rows,damaged_key,name)
            local problems={}
            WC.Problem=function(t) problems[#problems+1]=t end
            C.Read()
            untilDone(function() return C.LoadLog.checkpointError=="Rejected "..name end)
            untilDone(function() return C.Ready() and C.LoadLog.read.ended end)
            assert(not C.LoadLog.read.restored,"recovery did not fold from journal")
            assert(#problems==0,"unexpected problem: "..tostring(problems[1]))
            assert(HarvestChecklistDB.checkpoint and HarvestChecklistDB.checkpoint.cut==HarvestDB.seq)
            local rebuilt=K.Decode(name,damaged_key,HarvestChecklistDB.checkpoint.blocks[name][damaged_key])
            assert(type(rebuilt)=="table" and rebuilt[scope..":"..life]=="Creature-0-1-1-1-7-00000000FF")
        """,kind)
    # Archive block damaged and first read by the checkpoint writer: rejects archive and folds journal.
    lua = world(SEED,chunks+[chunks[0].splitlines()[0]],None,manifest,start=False)
    lua.globals().ARCHIVE = lua.table_from(saved["checkpoint"],recursive=True)
    lua.execute(TRUST+DAMAGE+"""
        local text=HarvestDB.chunks[HarvestDB.seq]
        local scope=assert(K.Decode("head",ARCHIVE.cut,ARCHIVE.head).scope)
        local name="places.guids"
        HarvestArchiveDB=copy(ARCHIVE)
        local rows=HarvestArchiveDB.blocks[name]
        local life=1
        while not rows[K.ShardOf(name,scope..":"..life)] do life=life+1 end
        HarvestDB.chunks[HarvestDB.seq]=text.."\\n"..Harvest.Model.Line({kind="life",life=life,npc=7,guid="Creature-0-1-1-1-7-00000000EE"},1)
        HarvestDB.manifest=nil
        commit()
        DAMAGES.swapped(rows,K.ShardOf(name,scope..":"..life))
        local problems={}
        WC.Problem=function(t) problems[#problems+1]=t end
        C.Read()
        untilDone(function() return C.LoadLog.checkpointError=="Rejected "..name end)
        untilDone(function() return C.Ready() and C.LoadLog.read.ended end)
        assert(not C.LoadLog.read.restored and #problems==0)
        assert(HarvestChecklistDB.checkpoint and HarvestChecklistDB.checkpoint.cut==HarvestDB.seq)
    """)
    # Every creature's life index in one shard, so an entry's part of its bucket is less than the bucket.
    lua = world(SEED,chunks,None,manifest,start=False)
    lua.globals().CHECKPOINT_LUA = (Path(ADDON)/"Checkpoint.lua").read_text(encoding="utf-8")
    lua.execute("""
        local name="places.lifeAt"
        K.SHARDS[name]=1
        C.Read() finish()
        local f,tx=C.Facts(),C.JournalTx()
        local d=getmetatable(f.lifeAt)
        -- An entry is charged its equal part of its bucket's uncompressed bytes, as written and as read.
        local bucket,bytes=K.Decode(name,1,HarvestChecklistDB.checkpoint.blocks[name][1])
        local count=0
        for _ in pairs(bucket) do count=count+1 end
        local per=math.max(1,math.floor(bytes/count))
        assert(count>1 and per<bytes)
        for _,n in pairs(d.cache) do assert(n.bytes==per,n.bytes) end
        local prev=K.BUDGET
        K.BUDGET=0
        local k=K.Keys(f.lifeAt)()
        K.Has(f.lifeAt,k)
        K.BUDGET=prev
        collectgarbage("collect")
        k=nil
        for key in pairs(bucket) do
            if d.values[key]==nil and d.cache[key]==nil and d.weak[key]==nil then k=key break end
        end
        assert(k and K.Has(f.lifeAt,k))
        local before=tx.bytes
        local first=f.lifeAt[k]
        assert(type(first)=="table" and tx.bytes-before==per,tx.bytes-before)
        -- The file run a second time (dev-load) works on the directories the first run built.
        assert(loadstring(CHECKPOINT_LUA,"@Checkpoint.lua"))()
        K.SHARDS[name]=1
        K.BUDGET=0
        assert(K.Has(f.lifeAt,k))
        K.BUDGET=prev
        assert(K.Has(f.lifeAt,k))
        first=nil
        collectgarbage("collect")
        local again=f.lifeAt[k]
        assert(type(again)=="table","a bucket marked by one run was misread by the other")
        local seen=0
        for _ in K.Keys(f.lifeAt) do seen=seen+1 end
        assert(seen==count)
    """)
    # A write that changes some of a bucket's entries charges each its part of the whole bucket.
    lua.execute("""
        local name="places.stretches"
        K.SHARDS[name]=1
        local function write(saved,seq,change)
            local roots={places={stretches={}}}
            local head=saved and K.Decode("head",saved.cut,saved.head)
            local tx=K.Open(roots,saved,head,function(n) error("rejected "..n) end)
            tx.seq,tx.line=seq,1
            for k,v in pairs(change) do roots.places.stretches[k]=v end
            tx.line=nil
            local out=K.Freeze(tx,{roots={[seq]=seq},bytes=0,generation="g"},seq,"A")(function() end,{blocks=0})
            return out,getmetatable(roots.places.stretches)
        end
        local first=write(nil,1,{a={n=1},b={n=2},c={n=3}})
        local out,d=write(first,2,{b={n=4}})
        local bucket,bytes=K.Decode(name,1,out.blocks[name][1])
        assert(bucket.a.n==1 and bucket.b.n==4 and bucket.c.n==3)
        assert(d.cache.b.bytes==math.max(1,math.floor(bytes/3)),d.cache.b.bytes)
    """)
    # Play changes a large block while the writer, paused inside its copy or comparison, holds it: the
    # block written is the value the journal left, never the edited one or a mix of both.
    lua.execute("""
        local name="x.pages"
        local function big(tag)
            local v={}
            for i=1,400 do v[i]={tag=tag,i=i,rows={i,i+1,i+2}} end
            return v
        end
        local function open(saved,seq)
            local roots={x={pages={}}}
            local head=saved and K.Decode("head",saved.cut,saved.head)
            local tx=K.Open(roots,saved,head,function(n) error("rejected "..n) end)
            tx.seq,tx.line=seq,1
            return roots,tx
        end
        local roots,tx=open(nil,1)
        roots.x.pages.a=big("first")
        tx.line=nil
        local first=K.Freeze(tx,{roots={[1]=1},bytes=0,generation="g"},1,"A")(function() end,{blocks=0})
        roots,tx=open(first,2)
        local changed=big("first")
        changed[400].tag="journal" -- the journal changed the block's last row only: the comparison is long
        roots.x.pages.a=changed
        tx.line=nil
        local writer=coroutine.create(K.Freeze(tx,{roots={[2]=2},bytes=0,generation="g"},2,"A"))
        local ok,out=coroutine.resume(writer,coroutine.yield,{blocks=0})
        for _=1,60 do ok,out=coroutine.resume(writer) assert(ok,out) end
        assert(coroutine.status(writer)=="suspended","the writer should still be holding the block")
        tx.live=true
        local page=roots.x.pages.a
        page[400].tag="first" -- play puts it back as it was before: the live table now equals the prior
        tx.live=nil
        repeat ok,out=coroutine.resume(writer) assert(ok,out) until coroutine.status(writer)=="dead"
        local written=K.Decode(name,"a",out.blocks[name].a)
        assert(#written==400,"the written block holds "..#written.." rows")
        assert(written[400].tag=="journal","the block was kept as before the journal changed it")
        for i=1,399 do assert(written[i].tag=="first","row "..i.." was written changed") end
        assert(roots.x.pages.a[400].tag=="first","play's edit was lost")
    """)
    # The journal's read folds a new life whose page is still to be read, and pauses in that read: a
    # reader meanwhile finds every life the creature's index names, and nothing rejects the checkpoint.
    lua.execute("""
        local T=C.Places
        local function open(saved)
            local roots={places=T.Facts()}
            local head=saved and K.Decode("head",saved.cut,saved.head)
            local tx=K.Open(roots,saved,head,function(n) error("rejected "..n) end)
            return roots.places,tx
        end
        local session={kind="session",schema=17,time=1,start="login",nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",
            nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"}
        local function edge(life)
            return {kind="edge",edge="near",npc=9,life=life,near=15,dead=false,loading=false,tap=false,combat=false,
                target=false,threat=-1,mine=false,map=7,x=500+life,y=500,ms=life,speed=0}
        end
        local f,tx=open(nil)
        tx.seq,tx.line=1,1
        T.Add(f,session,1,"s",45)
        for life=1,3 do tx.line=life+1 T.Add(f,edge(life),1+life,"s",45) end
        tx.line=nil
        assert(T.LifeCount(f,9)==3)
        local saved=K.Freeze(tx,{roots={[1]=1},bytes=0,generation="g"},1,"A")(function() end,{blocks=0})
        local g,later=open(saved)
        later.seq=2
        local paused=0
        local fold=coroutine.create(function()
            K.Slice(function() paused=paused+1 coroutine.yield() end)
            later.line=1
            T.Add(g,edge(4),10,"s",45)
            later.line=nil
        end)
        assert(coroutine.resume(fold))
        assert(coroutine.status(fold)=="suspended" and paused>0,"the fold never paused in the page's read")
        local n=T.LifeCount(g,9)
        for i=1,n do assert(T.LifeAt(g,9,i),"life "..i.." of "..n.." named and lacking") end
        assert(not later.rejected,"a reader during the fold's pause rejected the checkpoint")
        repeat assert(coroutine.resume(fold)) until coroutine.status(fold)=="dead"
        assert(T.LifeCount(g,9)==4 and T.LifeAt(g,9,4) and not later.rejected)
    """)


def pressure(chunks,saved,manifest):
    lua = world(SEED,chunks,saved,manifest,start=False)
    lua.execute("""
        InCombatLockdown=function() return true end
        C.Read()
        for i=1,5 do TICK(1/60,true) end
        assert(not C.Ready())
        InCombatLockdown=function() return false end
        C.Game.ItemName=function() return nil end
        C.Game.QuestTitle=function() return nil end
        finish()
        local tx=C.journal.tx
        K.BUDGET=256
        S.focus(C.BookPlaces.thing("npc:8"))
        untilDone(function() return S.owners.focus.hold["npc:8"] end)
        local value=S.book.npcs[8]
        local d=getmetatable(S.book.npcs)
        for id in K.Keys(S.book.npcs) do assert(S.book.npcs[id]) end
        assert(d.cache[8] and d.pins[8] and d.cache[8].value==value)
        assert(tx.bytes<=K.BUDGET+d.cache[8].bytes)
        S.focus(nil)
        assert(tx.bytes<=K.BUDGET and not d.pins[8])
        X.fields(S.entry("npc",8))
        X.fields(S.entry("npc",2))
        assert(X.waitItem[200] and X.waitQuest[5])
        C.Game.ItemName=function() return "Loaded item" end
        C.Game.QuestTitle=function() return "Loaded quest" end
        assert(X.arrived(X.waitItem,200) and X.arrived(X.waitQuest,5))
        assert(not X.waitItem[200] and not X.waitQuest[5])
    """)


# A tree's own cold read of many small real chunks, and the saves it leaves
def _scale_cold(chunks, addon_root=DEFAULT_ADDON_ROOT):
    cold=world(SEED,chunks,start=False,addon_root=addon_root)
    cold.execute("""
        local M,d=Harvest.Model,HarvestDB
        local head={kind="session",install="A",character="c1",schema=31,start="reload",
            nameplateMaxDistance="45",nameplateShowAll="1",nameplateShowFriendlyNpcs="1",
            nameplateShowEnemies="1",nameplateShowEnemyMinus="1",nameplateShowOffscreen="1"}
        local edge={kind="edge",edge="near",map=77,x=200,y=400,near=15,speed=0,
            loading=false,dead=false,combat=false,threat=-1,tap=false,mine=false}
        local life=0
        for i=2,1329 do
            head.time=2000+i*10
            local rows={M.Line(head,0)}
            for j=1,(i<=310 and 9 or 8) do
                life=life+1
                edge.npc,edge.life=10000+life%1393,life
                rows[#rows+1]=M.Line(edge,j)
            end
            d.chunks[i]=table.concat(rows,"\\n")
        end
        d.seq=1329
        C.journal.before=d.seq
    """+TRUST+DETAIL+"""
        C.Read() finish()
        assert(detail(7,7).moved)
        untilDone(function() return not S.pending("keep:base:7:7") end)
    """)
    g=cold.globals()
    return cold, "HarvestChecklistDB="+literal(plain(g.HarvestChecklistDB))+"\nHarvestDB="+literal(plain(g.HarvestDB))


def scale(chunks):
    """Many small real chunks, with the full directory in the warm load."""
    cold, sv = _scale_cold(chunks)
    g=cold.globals()
    # a creature's lives in pages, each one block
    pages=len(list(g.HarvestChecklistDB.checkpoint.blocks["places.lives"].keys()))
    lives,expected=cold.execute("""
        local cp=HarvestChecklistDB.checkpoint
        local lives,expected=0,0
        for _,page in pairs(K.UnpackDir('places.lives',cp.blocks['places.lives'],cp.cut)) do lives=lives+#page end
        for _,index in pairs(K.UnpackDir('places.lifeAt',cp.blocks['places.lifeAt'],cp.cut)) do expected=expected+math.ceil(index.n/64) end
        return lives,expected""")
    assert lives==10937 and pages==expected, (lives, pages, expected)
    projection=literal(plain(g.HarvestChecklistDB))
    print("Scale blocks, lives, life pages, SV constants and byte bound, literal bytes",
          cold.eval("C.LoadLog.read.kept.blocks"),lives,pages,budget(cold),len(projection.encode()))
    def _scale_restore(addon_root):
        lua = world(SEED, [], start=False, addon_root=addon_root)
        lua.execute(_scale_cold(chunks, addon_root)[1]+"\nC.journal.before=HarvestDB.seq")
        work_budget.install_clock(lua)
        lua.execute(DETAIL+"OLD=HarvestDB.seq\n"+TRAP)
        metrics = lua.execute("""
            local count, unpack, pack = 0, C.Game.Unpack, C.Game.Pack
            local step, peak, emptyYields = TICK, 0, 0
            TICK = function(...)
                local c0, s0, w0 = count, WC.WorkStats.steps, WORK_INSTRUCTIONS()
                step(...)
                peak = math.max(peak, WORK_INSTRUCTIONS() - w0)
                if not C.Ready() and count == c0 and WC.WorkStats.steps == s0 then
                    emptyYields = emptyYields + 1
                end
            end
            C.Game.Unpack = function(...) count = count + 1 return unpack(...) end
            C.Game.Pack = function() error("unexpected warm write") end
            local w0 = WORK_INSTRUCTIONS()
            C.journal.login.scripts.OnEvent(C.journal.login, "PLAYER_ENTERING_WORLD")
            local elapsed = untilDone(C.Ready)
            local readyWork = WORK_INSTRUCTIONS() - w0
            local beforeReads = count
            local pageStart = WORK_INSTRUCTIONS()
            WowCompanionCompendium.BookNav:Push(C.BookPlaces.thing("npc:7"))
        """+OPEN+"""
            assert(count == beforeReads, "click decoded " .. (count - beforeReads) .. " blocks")
            assert(#WowCompanionCompendium.BookList.items() > 0 and WowCompanionCompendium.BookNav:Top().place.key == "npc:7")
            local interactiveWork = WORK_INSTRUCTIONS() - pageStart
            -- Restore Pack after warm ready/open so the opened page's own lazy extent cache can persist.
            C.Game.Pack = pack
            untilDone(function() return not U.model.pendingModel end)
            assert(S.entry("npc", 7).personal)
            local reads = count
            for _, j in pairs(S.jobs) do assert(not j.place or j.entry.npc == 7) end
            local p, n = detail(7, 7)
            assert(p.moved and RAW == 0 and S.solves == 0 and not C.LoadLog.read.kept)
            assert(not X.cachedPosting("byMap", 77), "opened an unrelated map list")
            assert(elapsed + n <= 6 and reads < 30, table.concat({elapsed, n, reads}, ","))
            assert(emptyYields == 0, "empty yields before scale ready: " .. tostring(emptyYields))
            for _, place in ipairs({P.thing("item:159"), P.list("zone", 77, "Remote")}) do
                local before = count
                U.push(place)
                assert(count == before, place.id .. " decoded " .. (count - before) .. " blocks during push")
                untilDone(function() return not U.model.pendingModel end)
                assert(#WowCompanionCompendium.BookList.items() > 0 and WowCompanionCompendium.BookNav:Top().place.id == place.id and not C.LoadLog.jobError)
            end
            TICK = step
            local ms = peak / (...)
            assert(ms <= WC.SLICE, "Compendium frame exceeded slice: "..ms.." ms")
            return {
                scale_frames = elapsed,
                scale_detail_frames = n,
                scale_reads = reads,
                scale_peak_frame = peak,
                scale_ready_work = readyWork,
                scale_interactive_work = interactiveWork,
            }
        """, work_budget.INSTR_PER_MS)
        return {k: int(v) for k, v in metrics.items()}

    work_budget.compare_to_base("compendium_cow_scale", _scale_restore, fixture=(work_fixture(), chunks))
    plus=world(SEED,[],start=False)
    plus.execute(sv+"""
        local d,M=HarvestDB,Harvest.Model
        OLD=d.seq
        local lines={M.Line({kind="session",start="reload",character="c1",install="A",time=20000,schema=31},0)}
        local n=#lines[1]
        while n<48375 do
            local line=M.Line({kind="kill",npc=8,map=77,x=300,y=500},#lines)
            n=n+1+#line
            lines[#lines+1]=line
        end
        d.seq=OLD+1
        d.chunks[d.seq]=table.concat(lines,"\\n")
        C.journal.before=d.seq
    """+TRUST+TRAP)
    work_budget.install_clock(plus)
    print("Scale suffix bytes, fold and write work, changed blocks", plus.execute("""
        C.Read() finish()
        local r,d=C.LoadLog.read,HarvestChecklistDB
        assert(not C.Facts().seenAt and not d.checkpoint.blocks["places.seenAt"])
        assert(RAW==1 and r.restored==OLD and r.kept.blocks>=2 and r.kept.blocks<=4 and r.kept.ended, tostring(r.kept.blocks))
        assert(#X.forMap(77)==1395 and X.forMap(77)[1395].npc==8)
        return #HarvestDB.chunks[OLD+1],r.phases.suffix.ms,r.phases["checkpoint write"].ms,r.kept.blocks
    """))


def heat():
    make = world(SEED, [], start=False)
    text = make.execute("""
        local head={kind="session",install="A",character="c1",time=1000,schema=31,start="login"}
        local at={kind="at",sample=1,art=1,map=7,x=502,y=502,loading=false,eligible=true,
            restricted=false,missing=0,complete=true,nameplateMaxDistance="45",nameplateShowAll="1",
            nameplateShowEnemies="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemyMinus="1",
            nameplateShowOffscreen="1",rows={{life=9,npc=4,near=3,dead=false,mine=false,
                combat=false,threat=-1,tap=false}}}
        for k,v in pairs(at) do if k:match("^nameplate") then head[k]=v end end
        local lines={Harvest.Model.Line(head,0)}
        for i=1,129 do
            at.sample,at.x=i,500+i
            lines[#lines+1]=Harvest.Model.Line(at,i)
        end
        return table.concat(lines,"\\n")
    """)
    pack = """
        CompendiumPlaces={mine={schema=4,step=4,journal={},maps={[7]=PACK_MAP},
                entries={["4:7"]=ENTRY("",0,0)}}}
        local f=C.Facts()
        assert(f.passCount[7]==129 and f.walked["7:0"])
        local e=S.entry("npc",4) or {npc=4,maps={[7]=1}}
        C.BookLayers.resolveFused(e,7,"map")
        untilDone(function() return not S.pending("fused:4:7") and not S.pending("passes:4:7") end)
        local v=C.BookLayers.peekFused(e,7)
        assert(v and v.cursor==129 and v.open.n>0)
        local t={E=v.E,Y=v.Y,rows=v.rows,peak=v.peak,outline=v.outline and v.outline.rows,open={}}
        for i=1,v.open.n do
            local c=v.open[i]
            t.open[i]={c.key,c.w,c.d}
        end
        return t
    """
    cold=world(SEED,[text],start=False)
    spatial_fixture(cold)
    cold.execute(TRUST+"C.Read() finish()")
    expected=plain(cold.execute(pack))
    saved=plain(cold.globals().HarvestChecklistDB)
    assert saved["later"]["places"]["4:7"]["passes"]
    warm=world(SEED,[text],saved,plain(cold.globals().HarvestDB.manifest))
    spatial_fixture(warm)
    warm.execute('C.Places.Pass=function() error("replayed covered disk") end')
    assert plain(warm.execute(pack))==expected
    print("Paged passes, exposure, winners, density cells, ranks and outline agree")


def yielding_each():
    """Lua 5.1 forbids yielding inside OP_TFORLOOP; K.Each + scheduled models must yield in loop bodies."""
    lua = world(SEED, [], start=False)
    lua.execute(OPEN + """
        local root = { vals = {} }
        local tx = K.Open({ book = root })
        tx.seq, tx.line = 1, 1
        for i = 1, 5 do root.vals[i] = i * 10 end
        tx.line = nil
        local co = coroutine.create(function()
            local sum = 0
            K.Slice(coroutine.yield)
            for k, v in K.Each(root.vals) do
                K.Pace()
                sum = sum + k + v
            end
            K.Slice(nil)
            return sum
        end)
        local yields, ok, res = 0
        while coroutine.status(co) ~= "dead" do
            ok, res = coroutine.resume(co)
            assert(ok, "K.Each yield failed: " .. tostring(res))
            if coroutine.status(co) ~= "dead" then yields = yields + 1 end
        end
        assert(yields == 5 and res == 165, tostring(yields) .. ":" .. tostring(res))

        -- Scheduled restored models across zone, professions, item, and recipe with unconditional pace yielding.
        C.Read()
        untilDone(function() return C.Ready() and S.claimsReady() and not next(S.jobs) end)
        local me = C.BookFormat.me()
        S.book.taxis = S.book.taxis or {}
        S.book.recipes = S.book.recipes or {}
        S.book.crafts = S.book.crafts or {}
        S.book.taxis[7] = { [me] = { t = 100, rows = { { node = 1, x = 500, y = 500, known = true } } } }
        S.book.recipes[me] = { [999] = true }
        S.book.crafts[999] = { [me] = { n = 2, line = 171, lo = 1, hi = 5, places = {} } }
        CompendiumProfessions.Recipes[999] = { "Test Elixir", { 100, 1 }, { 100, 1 } }
        CompendiumProfessions.LineRecipes[171] = { 999 }
        C.journal.tx = C.journal.tx or {}
        C.journal.tx.restored = true
        -- An exhausted paint turn leaves the visible rows intact. Navigation cancels
        -- its continuation before publishing the next page synchronously.
        local rows, model = WowCompanionCompendium.BookList.items(), U.model
        S.dirty("list")
        local paint = assert(S.jobs["Compendium paint"])
        assert(not WC.Step(paint, 0))
        assert(U.model == model and WowCompanionCompendium.BookList.items() == rows)
        U.push(P.thing("npc:7"))
        assert(not WC.Scheduled(paint) and U:Top().place.key == "npc:7")
        untilDone(function() return not U.listDirty and not U.model.pendingModel end)
        assert(U:Top().place.key == "npc:7" and not C.LoadLog.jobError)
        local totalYields = 0
        local origPace = S.pace
        S.pace = function()
            if coroutine.running() then
                totalYields = totalYields + 1
                coroutine.yield()
            end
        end
        local P, LM = C.BookPlaces, C.BookListModel
        local reader = WowCompanionCompendium.BookReader()
        for _, place in ipairs({
            P.list("zone", 7, "Zone 7"),
            P.list("recipes", nil, "Professions"),
            P.thing("item:100"),
            P.thing("recipe:999"),
        }) do
            local ent = { place = place, filter = "all" }
            LM.prepare(ent, nil, reader)
            untilDone(function() return not S.pending("model:" .. tostring(reader)) end)
            assert(not C.LoadLog.jobError, "model failed on " .. tostring(place.set or place.key) .. ": " .. tostring(C.LoadLog.jobError))
        end
        S.pace = origPace
        assert(totalYields >= 4, "expected forced yields across K.Each models, got " .. tostring(totalYields))
    """)


def main():
    traversal()
    yielding_each()
    writer()
    chunks=inputs(SEED,True)
    saved,m=warm(chunks)
    suffix(chunks,saved,m)
    pressure(chunks,saved,m)
    heat()
    failures(chunks,saved,m)
    damage(chunks,saved,m)
    scale(chunks)
    print("test_compendium_cow_cache: ok")


if __name__=="__main__":
    main()
