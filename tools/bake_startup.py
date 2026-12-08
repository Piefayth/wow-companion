"""Bake an account-local Compendium prefix from the real closed Harvest save.

 python tools/bake_startup.py HARVEST.lua MAP-ANSWERS.txt OUT.lua --map 1454
 Developer dependencies: lupa (Lua 5.1), cbor2. Output is private; do not distribute.
 Answers are the client's measured m/zone rows plus a 'client BUILD LOCALE' line;
 hydration checks every used map and projected point again. No simulated terrain.
"""
import argparse
import base64
import hashlib
import re
import sys
import zlib
from pathlib import Path
from time import perf_counter
import luagame

ROOT = Path(__file__).resolve().parents[1]
ADD = ROOT / "addon"
C = ADD / "Harvest_Checklist"


def contract():
    files = ["Harvest/Model.lua", *("Harvest_Checklist/"+n+".lua" for n in
        ("Records","Checklist","Grid","Creatures","Places","Book","Game"))]
    h = hashlib.sha256()
    for name in files:
        h.update((ADD/name).read_text(encoding="utf-8-sig").encode()+b"\0")
    # The tab does not run at bake time. Bind its checkpoint consumers, not its
    # drawing code; game-dependent zone projections are also rechecked on restore.
    tab = (C/"BookFind.lua").read_text(encoding="utf-8-sig")
    for declaration, closing in (
        ("function FX.wide(", "\nend\n"),
        ("function FX.zoneOf(", "\nend\n"),
        ("local function onZone(", "\nend\n"),
        ("local function store(", "\nend\n"),
        ("local function prepare(", "\nend\n"),
        ("C.OnRecord(", "\nend, B.RECORD_KINDS)\n"),
        ("function C.RestoreBook(", "\nend\n"),
    ):
        start = tab.index("\n"+declaration)+1
        end = tab.index(closing, start)+len(closing)
        h.update(tab[start:end].encode()+b"\0")
    h.update(Path(__file__).read_text(encoding="utf-8-sig").encode()+b"\0")
    # Bind the decoding contract too, excluding only its own embedded digest.
    reader, n = re.subn(r'(seed.format ~= ")[0-9a-f]{64}(")', r'\1VERSION\2',
                        (C/"Seed.lua").read_text(encoding="utf-8-sig"))
    assert n == 1
    h.update(reader.encode()+b"\0"+(ROOT/"tools/startup_graph.lua").read_text(encoding="utf-8").encode())
    return h.hexdigest()


def enc(raw):
    return base64.b64encode(zlib.compress(raw, 4)).decode("ascii")


def plain(v):
    if not hasattr(v, "items"):
        return v
    d = {k: plain(x) for k, x in v.items()}
    if d and all(type(k) is int and 1 <= k <= len(d) for k in d):
        return [d[i] for i in range(1, len(d)+1)]
    return d


class Pages:
    def __init__(self, family):
        self.family = family
        self.out, self.group, self.n = [], [], 0

    def emit(self, *row):
        row = list(map(plain, row))
        n = len(cbor2.dumps(row))
        if self.n + n > 48000:
            self.flush()
        self.group.append(row)
        self.n += n

    def flush(self):
        if self.group:
            rows = self.group
            if self.family == "links":
                # Three modes; flat triples retain reference identity without a
                # throwaway decoded table for every edge.
                fields = [[], [], []]
                for owner, mode, key, value in rows:
                    fields[mode-1].extend((owner, key, value))
                rows = fields
            self.out.append(enc(cbor2.dumps([self.family, len(self.out)+1, rows])))
            self.group, self.n = [], 0


def capture(L, path):
    from taint_audit import send
    L.execute((C/"Records.lua").read_text(encoding="utf-8-sig"))
    query=L.execute("""local q,keys={},{};for k in pairs(HarvestDB.chunks) do keys[#keys+1]=k end;table.sort(keys)
        for _,k in ipairs(keys) do local inside
            HarvestChecklist.Records.Reader(HarvestDB.chunks[k])(function(r)
                if r.kind=="session" then inside=r.instance and r.instance~="none" elseif r.kind=="instance" then inside=r.type and r.type~="none" end
                if not inside and r.map and r.map>0 then
                    local m=q[r.map] or {};q[r.map]=m
                    if r.x and r.y then local cell=math.floor(r.x)*100000+math.floor(r.y);m[cell]=m[cell] or {r.x,r.y} end
                end
            end)
        end;return q""")
    ids=sorted(query.keys())
    lines=[send("WowCompanion_Strip.Send('client '..select(2,GetBuildInfo())..' '..GetLocale())")]
    def batch(seq,n=48):
        for i in range(0,len(seq),n): yield seq[i:i+n]
    for block in batch(ids):
        lines.extend(send("local R=HarvestChecklist.Game;local a={}; for _,id in ipairs({"+",".join(map(str,block))+
                    "}) do local m=R.MapInfo(id);local x,y=R.MapSize(id);assert(m and m.mapType); a[#a+1]=string.format('m %d %d %.17g %.17g',id,m.mapType,x or 0,y or 0) end;WowCompanion_Strip.Send(table.concat(a,string.char(10)))").splitlines())
    queries=[]
    for row in lines[1:]:
        _,id,typ,*_=row.split()
        if int(typ)<3:
            queries.extend((int(id),k,*plain(v)) for k,v in query[int(id)].items())
    for block in batch(queries):
        values=",".join("{%d,%d,%.17g,%.17g}"%q for q in block)
        lines.extend(send("local a={};local R=HarvestChecklist.Game;for _,q in ipairs({"+values+
            "}) do local m,k,x,y=unpack(q);local z=R.MapAt(m,x/1000,y/1000);local r;"
            "if z and z.mapID~=m and z.mapType and z.mapType>=3 then local x0,x1,y0,y1=R.MapRect(z.mapID,m); if x0 and x1>x0 and y1>y0 then r=string.format('z %d %d %d %.17g %.17g %.17g %.17g',m,k,z.mapID,x0,x1,y0,y1) end end;"
            "a[#a+1]=r or string.format('f %d %d',m,k) end;WowCompanion_Strip.Send(table.concat(a,string.char(10)))").splitlines())
    assert len(lines)==1+len(ids)+len(queries),"incomplete map capture"
    path.write_text("\n".join(lines)+"\n",encoding="utf-8")


def verify(L, seed_source, source, original):
    """Restore with the production reader; compare the entire graph, both directions, including aliases and keyed lives."""
    g=L.globals()
    L.execute(seed_source); seed=g.HarvestChecklist.StartupSeed
    g.SEED_ORACLE=original
    g.INFLATE=lambda s,method: zlib.decompress(base64.b64decode(s)).decode("utf-8") if s in source else s
    g.READ_PAGE=lambda s: L.table_from(cbor2.loads(zlib.decompress(base64.b64decode(s))),recursive=True)
    g.TEST_BUILD,g.TEST_LOCALE=seed.build,seed.locale
    L.execute("""GetBuildInfo=function() return '',TEST_BUILD end; GetLocale=function() return TEST_LOCALE end
        Enum.CompressionMethod={Zlib=1};C_EncodingUtil={DecodeBase64=function(s)return s end,DecompressString=INFLATE,DeserializeCBOR=READ_PAGE}
        HarvestChecklist.ZoneOfRecord=function(m,x,y) return ZONES[m..":"..(math.floor(x)*100000+math.floor(y))] or nil end""")
    R = g.HarvestChecklist.Game
    L.execute((C/"Game.lua").read_text(encoding="utf-8-sig"))
    D = g.HarvestChecklist.Game
    D.MapInfo, D.MapSize = R.MapInfo, R.MapSize
    L.execute((C/"Seed.lua").read_text(encoding="utf-8-sig"))
    L.execute("""local c=HarvestChecklist;local seed=c.StartupSeed
        local function restore()
            c.StartupSeed=seed;local q={}
            for k in pairs(HarvestDB.chunks) do q[#q+1]=k end;table.sort(q,function(a,b)return a>b end)
            local rd=assert(c.SeedReader(q,HarvestDB.seq,function()end))
            local done,x,cut,scope;repeat done,x,cut,scope=rd(function()return false end) until done
            return x,cut,scope
        end
        local x,cut,scope=restore(); assert(x,c.LoadLog.seedError or "checkpoint refused");assert(cut==HarvestDB.seq and scope==c.LoadLog.read.scope)
        assert(type(x.zones)=="table"); x.zones=nil -- validated game map lookup cache, not journal observations
        local seen,rev,pending={},{},{}
        local function equal(a,b)
            assert(type(a)==type(b),"type mismatch")
            if type(a)~="table" then assert(a==b,"value mismatch");return end
            if seen[a] then assert(seen[a]==b,"lost alias");return end
            assert(not rev[b],"aliased independent nodes");seen[a],rev[b]=b,a
            local n,m=0,0
            for k,v in pairs(a) do
                n=n+1
                if type(k)=="table" then pending[#pending+1]={k,v,b} else equal(v,b[k]) end
            end
            for _ in pairs(b) do m=m+1 end
            assert(n==m,"field count differs")
        end
        equal(SEED_ORACLE,x)
        local i=1
        while i<=#pending do local row=pending[i];equal(row[2],row[3][assert(seen[row[1]],"unbound key")]);i=i+1 end
        local k,raw=next(HarvestDB.chunks);HarvestDB.chunks[k]=raw:sub(1,-2)..(raw:sub(-1)=="x" and "y" or "x")
        assert(restore()==nil,"accepted a same-size prefix edit");HarvestDB.chunks[k]=raw
        local removed=HarvestDB.chunks[k];HarvestDB.chunks[k]=nil
        assert(restore()==nil,"accepted missing chunk");HarvestDB.chunks[k]=removed
        local size=c.Game.MapSize;c.Game.MapSize=function(id)local w,h=size(id);return w+1,h end
        assert(restore()==nil,"accepted changed map dimensions");c.Game.MapSize=size
        local locale=TEST_LOCALE;TEST_LOCALE="changed";c.StartupSeed=seed
        assert(not c.SeedReader({},HarvestDB.seq),"accepted foreign locale");TEST_LOCALE=locale
        local last=seed.nodes[#seed.nodes];seed.nodes[#seed.nodes]="broken";assert(restore()==nil,"accepted corrupt page");seed.nodes[#seed.nodes]=last
        local n=#seed.links;local p=seed.links[n];seed.links[n]=nil
        assert(not restore(),"accepted truncated link pages");seed.links[n]=p
        seed.nodes[1],seed.nodes[2]=seed.nodes[2],seed.nodes[1]
        assert(not restore(),"accepted reordered pages")
        seed.nodes[1],seed.nodes[2]=seed.nodes[2],seed.nodes[1]
        -- Interrupt once the prefix is verified. An earlier byte edited while
        -- decoding must invalidate even when the earlier check has passed.
        local q={};for i in pairs(HarvestDB.chunks) do q[#q+1]=i end
        table.sort(q,function(a,b)return a>b end);c.StartupSeed=seed
        local phase;local rd=c.SeedReader(q,HarvestDB.seq,function(p)phase=p end)
        assert(not rd(function()return phase=="map answers" end))
        local k=q[#q];local old=HarvestDB.chunks[k];HarvestDB.chunks[k]=old.."!"
        local done,x=rd(function()return false end)
        assert(done and not x,"accepted mid-restore edit");HarvestDB.chunks[k]=old
        assert(c.LoadLog.seedError);c.LoadLog.seedError=nil
    """)


def write(args):
    import cbor2
    stamp = contract()
    assert stamp in (C/"Seed.lua").read_text(encoding="utf-8-sig"), "fold contract changed; update Seed.lua and regenerate the checkpoint"
    L = luagame.runtime()
    g = L.globals()
    L.execute("Harvest={}; HarvestChecklist={}; Enum={UIMapType={Zone=3}}")
    L.execute((ADD / "Harvest/Model.lua").read_text(encoding="utf-8-sig"))
    L.execute(args.journal.read_text(encoding="utf-8-sig"))
    # No windows or game activity. Records, path, cells, book and solver are production Lua.
    L.execute("""local noop=function() end
        CreateFrame=function() return {SetScript=noop,RegisterEvent=noop} end
        WC={Background=function(fn) while not fn(math.huge) do end end}
        Harvest.On=noop; debugprofilestop=CPU_MS; GetTime=function() return CPU_MS()/1000 end
        Harvest.Chunks=function() return HarvestDB and HarvestDB.seq or 0, HarvestDB and HarvestDB.chunks, HarvestDB and HarvestDB.install end
        Harvest.CharacterID=function() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end
        geterrorhandler=function() return error end
        GetServerTime=function() error("historical input lacks its clock") end
        HarvestChecklist.Game={CVar=function() return nil end}
        MAPS={}; ZONES={}; QUERIES={}""")
    if args.capture:
        capture(L,args.answers)
    maps = {}
    build = locale = None
    for line in args.answers.read_text(encoding="utf-8-sig").splitlines():
        fields = line.split()
        if not fields:
            continue
        k = fields[0]
        if k == "client":
            build, locale = fields[1:]
            continue
        if k == "m":
            id, typ = map(int, fields[1:3]); w,h=map(float,fields[3:])
            maps[id] = [id,typ,w,h]
            g.MAPS[id] = L.table_from({"mapType":typ,"w":w,"h":h})
        elif k in ("z","f"):
            key = fields[1]+":"+fields[2]
            g.ZONES[key] = False if k=="f" else L.table_from(dict(zip(
                ("map","x0","x1","y0","y1"),[int(fields[3]),*map(float,fields[4:])])))
    if not build or not locale:
        raise ValueError("Missing 'client BUILD LOCALE' line in map answers")
    L.execute("""local R=HarvestChecklist.Game
        function R.MapInfo(id) return assert(MAPS[id],"missing map "..tostring(id)) end
        function R.MapSize(id) local r=R.MapInfo(id); return r.w,r.h end""")
    for name in ("Grid", "Records", "Checklist", "Places", "Creatures", "Book"):
        L.execute((C/(name+".lua")).read_text(encoding="utf-8-sig"))
    L.execute("""local c=HarvestChecklist; local b=c.Book; BOOK=b.Facts()
        c.OnRecord(function(r,time,who)
            local z
            if r.map and r.map>0 and r.x and c.Game.MapInfo(r.map).mapType<3 then
                local key=r.map..":"..(math.floor(r.x)*100000+math.floor(r.y))
                z=ZONES[key]
                if z==nil then error("missing zone: "..key.." "..r.x.." "..r.y) end
                if not QUERIES[key] then QUERIES[key]=z and {r.map,r.x,r.y,z.map,z.x0,z.x1,z.y0,z.y1} or {r.map,r.x,r.y,false} end
            end
            b.Add(BOOK,b.OnZone(r,z),time,who)
        end,b.RECORD_KINDS); c.Read(); assert(c.Ready())""")
    snapshot = L.eval("""function(map)
        local c=HarvestChecklist;local t=c.Places
        local s=c.Stores();local e=t.Stores()
        local out={book=BOOK,facts=s.facts,events=e.events,serial=e.serial,held=c.LoadLog.read.held,places={}}
        for _,k in ipairs({"whole","visited","points","lifted","clear","stamps"}) do out[k]=s[k] end
        for id,v in pairs(BOOK.npcs) do if v.maps[map] then
            local p=t.Places(s.facts,map,assert(c.Map(map)),id);c.Book.Drawn(p);if p.apart then c.Grid.Fill(p.apart) end
            out.places[id..":"..map]=(#p.spots>0 or #p.areas>0 or p.moved) and p or false
        end end
        return out end""")(args.map)
    nodes, links = Pages("nodes"), Pages("links")
    n = L.execute((ROOT/"tools/startup_graph.lua").read_text(encoding="utf-8"))(snapshot,nodes.emit,links.emit)
    nodes.flush(); links.flush()
    chunks = dict(g.HarvestDB.chunks.items())
    keys = sorted(chunks)
    def quoted(s):
        assert all(ch.isalnum() or ch in "+/=_-" for ch in s)
        return '"'+s+'"'
    tmp = args.out.with_suffix(".tmp")
    with tmp.open("w",encoding="ascii", newline="\n") as f:
        f.write("HarvestChecklist.StartupSeed={format=%s,install=%s,build=%s,locale=%s,cut=%d,scope=%d,\n" %
                (quoted(stamp),quoted(g.HarvestDB.install),quoted(build),quoted(locale),g.HarvestDB.seq,g.HarvestChecklist.LoadLog.read.scope))
        f.write("keys="+quoted(enc(cbor2.dumps([keys,len(nodes.out),len(links.out)])))+",maps="+quoted(enc(cbor2.dumps(
            [list(maps.values()),[plain(v) for v in g.QUERIES.values()]])))+",source={\n")
        for k in keys:
            f.write("[%d]=%s,\n"%(k,quoted(enc(chunks[k].encode("utf-8")))))
        for name, dataset in (("nodes",nodes),("links",links)):
            f.write("},"+name+"={\n")
            for blob in dataset.out:
                f.write(quoted(blob)+",\n")
        f.write("}}\n")
    verify(L,tmp.read_text(encoding="ascii"),set(enc(x.encode("utf-8")) for x in chunks.values()),snapshot)
    tmp.replace(args.out)
    print(f"{len(keys)} chunks; {n} graph nodes; {len(nodes.out)} data and {len(links.out)} link pages; {args.out.stat().st_size:,} bytes")


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("journal",type=Path);p.add_argument("answers",type=Path)
    p.add_argument("out",type=Path);p.add_argument("--map",type=int,required=True)
    p.add_argument("--capture",action="store_true",help="read the required map answers from the running client")
    a=p.parse_args(); t=perf_counter(); write(a);print(f"baked in {perf_counter()-t:.2f}s")
