"""Guarded release checks for Compendium foreground, lookahead and live passes."""
from wowsim.compendium import setup
from wowsim.compendium import OPEN, bookmap


def direct():
    from data.eglink_pack import reverse_index
    records = dict(quest=[(9, "a\tb\tc\td\te\tf\titem,2770,4")], flight=[], encounter=[], roll=[], instance=[])
    lua, _ = setup(17, plant=True, packs=True, closed=80)
    lua.globals().REVERSE = lua.table_from(reverse_index(records), recursive=True)
    lua.execute(OPEN + """
        local all=pairs
        local quests=CompendiumEGLink.quest
        assert(size(quests)==5714 and C.Claims.Reverse()==CompendiumEGLink.reverse)
        pairs=function(t) assert(t~=quests,"quest scan on demand"); return all(t) end
        for _,key in ipairs({"item:2770","quest:8508","spell:133","recipe:2660","npc:11735","object:1731"}) do
            U.push(P.thing(key))
            assert(#WowCompanionCompendium.BookList.items()>0 and WowCompanionCompendium.BookNav:Top().place.key==key,key)
            assert(not C.Ready())
        end
        pairs=all
        local members={}
        for i=1,102 do
            local e=C.Book.blank(700000+i)
            e.maps[MAP],e.attack=1,true
            e.offers[700001]={player="offer"}
            members[i]=e
        end
        local origForMap=X.forMap
        X.forMap=function(m) if m==MAP then return members end return origForMap(m) end
        C.BookFormat.questCounts=function() return {ready=0,offered=1,done=0} end
        local read,n=C.BookPlaces.thingRow,0
        C.BookPlaces.thingRow=function(...) n=n+1; return read(...) end
        U.push(P.home())
        assert(n==0 and size(S.owners[WowCompanionCompendium.BookReader()].keys)==0)
        -- Before claims finish, zone/nearby/todo wait behind one honest loading state without
        -- materializing provisional rows or headings.
        for _,set in ipairs({"zone","nearby","todo"}) do
            n=0
            U.push(P.list(set,MAP,set))
            assert(n==0 and #WowCompanionCompendium.BookList.stops()==0, set.." materialized provisional rows before claims: "..n)
            assert(WowCompanionCompendium.BookList.items()[1].key=="pending" and U.waiting and not U.model.count, set.." missing honest wait")
        end
        assert(not C.Claims.BuildReverse and not C.Claims.IndexReverse)
        C.Sources.EGLink=function() return {reverse={asks={}}} end
        assert(not C.Claims.Reverse())
        local pack={reverse=REVERSE}
        C.Sources.EGLink=function() return pack end
        local row=C.Claims.QuestsAsking(2770)[1]
        assert(row.quest==9 and row.amount==4)
    """)
    # Once journal and claims are settled, 102-row zone/nearby/todo lists materialize only the
    # visible viewport and bound lookahead/focus.
    lua2, _ = setup(17, plant=True, claims=True)
    lua2.execute(OPEN + """
        for _=1,500 do
            tick()
            if S.mapsReady() and S.during and S.during.warmed then break end
        end
        assert(S.mapsReady() and S.during and S.during.warmed, "claims/prewarm did not settle for viewport test")
        local members={}
        for i=1,102 do
            local e=C.Book.blank(700000+i)
            e.maps[MAP],e.attack=1,true
            e.offers[700001]={player="offer"}
            members[i]=e
        end
        local origForMap=X.forMap
        X.forMap=function(m) if m==MAP then return members end return origForMap(m) end
        C.BookFormat.questCounts=function() return {ready=0,offered=1,done=0} end
        local read,n=C.BookPlaces.thingRow,0
        C.BookPlaces.thingRow=function(...) n=n+1; return read(...) end
        U.push(P.home())
        assert(n==0 and size(S.owners[WowCompanionCompendium.BookReader()].keys)==0)
        for _,set in ipairs({"zone","nearby","todo"}) do
            n=0
            U.push(P.list(set,MAP,set))
            assert(n>0 and n<=#WowCompanionCompendium.BookList.stops()+1 and n<102,set.." read "..n)
            assert(size(S.owners[WowCompanionCompendium.BookReader()].keys)<=n)
            assert(size(S.owners.lookahead.keys)<=16)
        end
        local R=WowCompanionCompendium.BookList
        R.choose(1)
        local old=S.owners.focus.subject
        R.choose(2)
        local current=S.owners.focus.subject
        assert(old and current and old~=current)
        tick()
        assert(S.owners.focus.subject==current and S.owners.focus.hold[current])
        print("cold direct pages, viewport",n,#R.stops())
    """)


def priority():
    lua, _ = setup(17, plant=True, claims=True, closed=50)
    lua.execute(OPEN + """
        local order={}
        local function schedule(name,tier)
            WC.Schedule({key=name,step=function()
                table.insert(order,name)
                return true
            end},tier)
        end
        for _,k in ipairs({"identity","fold","claims","search","write","solve"}) do schedule(k,3) end
        schedule("zone",2)
        schedule("links",1)
        schedule("input",0)
        local p=P.thing("item:159")
        U.push(p)
        assert(#WowCompanionCompendium.BookList.items()>0)
        local stale=P.thing("item:888888")
        S.follow("inspector",0,{stale})
        local old=S.jobs["read:"..stale.key]
        S.follow("inspector",0,{p})
        tick()
        assert(order[1]=="input" and not S.owners.inspector.hold[stale.key])
        assert(not old.queue and S.owners.inspector.hold[p.key])
        for i=1,200 do if #order==9 then break end tick() end
        assert(table.concat(order,",")=="input,links,zone,identity,fold,claims,search,write,solve")
        BOOKPAGE:Hide()
        local a={}
        for i=1,20 do a[i]=P.thing("item:"..(900000+i)) end
        S.follow("lookahead",1,a)
        assert(size(S.owners.lookahead.keys)==16)
        S.follow("visited",2,{a[1]})
        local shared=S.jobs["read:"..a[1].key]
        S.focus(a[1])
        assert(shared.tier==0)
        S.focus(nil)
        assert(shared.tier==1)
        S.follow("lookahead",1,{a[20]})
        assert(shared.tier==2 and not S.jobs["read:"..a[2].key])
        S.follow("lookahead",1,a)
        local initial=S.stats.decoded
        local solves=S.solves
        local ground,shape=C.Places.Places,C.Grid.Shape
        C.Grid.Shape=function() error("rasterized lookahead") end
        C.Places.Places=function() error("solved lookahead") end
        for i=1,16 do
            tick()
            assert(S.owners.lookahead.hold[a[i].key],"missed free quantum "..i)
            if size(S.owners.lookahead.hold)==20 then break end
        end
        C.Places.Places,C.Grid.Shape=ground,shape
        assert(not C.LoadLog.jobError and S.solves==solves)
        assert(size(S.owners.lookahead.hold)==20 and S.stats.decoded-initial==20)
        BOOKPAGE:Show()
        initial=S.stats.decoded
        U.push(a[7])
        assert(S.stats.decoded==initial,"click decoded twice")
        for _,item in ipairs(a) do S.visit(item) end
        S.visit(a[19])
        assert(#S.mru==16 and S.mru[1].key==a[19].key and S.mru[16].key==a[5].key)
        local use,id,notify=WC.Use,99876
        WC.Use=function(k)
            if k=="chatLinks" then
                return {recent=function(_,callback)
                    notify=callback
                    return {{data="item:"..id}}
                end}
            end
            return use(k)
        end
        S.recent()
        tick()
        assert(S.owners.recent.hold["item:99876"])
        id=99877
        notify()
        tick()
        assert(S.owners.recent.hold["item:99877"] and not S.owners.recent.hold["item:99876"])
        WC.Use=use
        local map=S.warmedMap
        local epoch=S.owners.zone.epoch
        C.Game.PlayerMap=function() return map+1 end
        S.wake()
        assert(S.owners.zone.subject==map+1 and S.owners.zone.epoch>epoch)
        print("preemption, stale focus, scroll, shared decode, MRU and zone passed")
    """)


def ownership():
    lua = bookmap()
    lua.execute("""
        local C=HarvestChecklist
        local S,P=C.BookStore,C.BookPlaces
        local function size(set) local n=0 for _ in pairs(set) do n=n+1 end return n end
        local ids={}
        for i=1,17 do ids[i]=P.thing("recipe:"..(800000+i)) end
        S.follow("lookahead",1,ids)
        local old=S.jobs["read:"..ids[1].key]
        local generation=C.Claims.Generation()
        CompendiumBaseline={meta={}}
        assert(C.Claims.Generation()~=generation)
        local first={}
        for i=1,16 do first[i]=ids[i] end
        S.follow("visited",2,first)
        local job=S.jobs["read:"..ids[1].key]
        assert(job~=old and not old.queue and job.tier==1 and job.askers.visited)
        assert(size(S.owners.lookahead.keys)==16)
        S.sliceEnd=math.huge
        S.resolve(job)
        assert(S.jobs["read:"..ids[17].key])
        S.runAllJobs()
        assert(size(S.owners.lookahead.hold)==17 and size(S.owners.visited.hold)==16)

        local block,failed=S.block,false
        WC.Problem=function(msg) assert(msg:find("failed read")) failed=true end
        S.block=function(p)
            if p==ids[1] then coroutine.yield() error("failed read") end
            return block(p)
        end
        CompendiumBaseline=nil
        S.follow("lookahead",1,ids)
        S.runAllJobs()
        assert(failed and not next(S.owners.lookahead.keys) and S.owners.lookahead.hold[ids[17].key])
        S.block=block

        local e=C.Book.blank(42)
        S.book.npcs[42]=e
        for map=7,9 do
            e.maps[map]=map
            C.Places.Add(C.Facts(),{kind="vendor",npc=42,map=map,x=200,y=250},50,1)
        end
        local one,two=S.mount(),S.mount()
        local before=S.solves
        local row=S.locations(e,7,one)
        assert(#row==1 and row[1].pending and size(S.jobs)==1)
        local shared=S.jobs["place:42:7"]
        S.locations(e,7,two)
        assert(shared.askers[one] and shared.askers[two])
        assert(one.awaited["42:7"] and two.awaited["42:7"])
        one.close()
        assert(not S.owners[one] and not next(one.awaited))
        assert(shared==S.jobs["place:42:7"] and shared.askers[two] and not shared.askers[one])
        S.runAllJobs()
        assert(S.solves==before+1 and S.locations(e,7,two)[1].placed.spots[1] and not next(S.jobs))
        two.close()
        assert(not S.owners[two])
        assert(#S.locations(e)==3 and size(S.jobs)==2)
        S.runAllJobs()
        print("single-map demand, shared owners, replacement and failed read passed")
    """)


def find():
    lua, _ = setup(17, plant=True, claims=True, closed=50)
    lua.execute(OPEN + """
        X.search("Claimed")
        S.sliceEnd=math.huge
        X.work(function() return false end,function() end)
        assert(not S.claimsReady() and S.searchWork())
        for _,key in ipairs({"quest:777","npc:900","object:903"}) do
            assert(X.hits[key],key)
        end
    """)
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(OPEN + """
        local calls=C.LoadLog.lookups or 0
        C.Spells.Each=function() error("spell scan") end
        X.search("newmatch")
        S.wake()
        for i=1,5000 do
            tick()
            if X.built and not X.job then break end
        end
        assert(X.built and X.n==0 and C.LoadLog.lookups==calls+1)
        for i=1,100 do
            C.Find.Set(X.ix,"item:"..(850000+i),{name={"elsewhere"}})
            X.search("newmatch")
            assert(not X.job)
        end
        C.Find.Set(X.ix,"item:888888",{name={"newmatcher"}})
        for i=1,10 do tick() if not X.job then break end end
        assert(X.n==1 and X.hits["item:888888"] and C.LoadLog.lookups==calls+1)
        C.Find.Remove(X.ix,"item:888888")
        for i=1,10 do tick() if not X.job then break end end
        assert(X.n==0 and C.LoadLog.lookups==calls+1)
        print("one lookup, incremental additions and removals")
    """)


def live():
    lua = bookmap()
    lua.execute("""
        local c=HarvestChecklist
        local t,m,s,g=c.Places,c.BookLayers,c.BookStore,c.Grid
        local f=t.Facts()
        c.Facts=function() return f end
        local id,map=44444,1451
        local e={npc=id,maps={[map]=1}}
        CompendiumPlaces={mine={schema=4,step=4,journal={},maps={[map]=PACK_MAP},
            entries={["44444:1451"]=ENTRY("",0,0)}}}
        t.Add(f,{kind="session",schema=31,install="A",seq=2,start="login",
            nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",nameplateShowEnemyMinus="1",
            nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},1,1)
        local unit={kind="unit",via="soft",dead=false,npc=id,map=map,x=500,y=500,near=15,
            combat=false,threat=-1,tap=false,mine=false,attack=true}
        local function write(i)
            t.Add(f,unit,i,1,45)
            s.onRecord(unit,i,"player")
        end
        local n=0
        for _,target in ipairs({500,5000}) do
            for i=n+1,target do write(i) end
            m.resolveFused(e,map,"map")
            s.runAllJobs()
            local before=m.peekFused(e,map)
            local rev=t.EvidenceRev(f,id,map)
            assert(before and rev>0 and #f.sights[id][map].events==target)
            local patches=s.stats.patches
            local blocked={{g,"Shape"},{g,"Union"},{g,"Outline"},{t,"Places"},
                {c.Fused,"MergeLive"},{c.BookIndex,"mark"}}
            for _,p in ipairs(blocked) do
                p[3]=p[1][p[2]]
                p[1][p[2]]=function() error("redundant "..p[2]) end
            end
            n=target+1
            write(n)
            local after,_,busy=m.resolveFused(e,map,"map")
            assert(not busy and after==before and t.EvidenceRev(f,id,map)==rev)
            assert(s.stats.patches==patches and #f.sights[id][map].events==n)
            for _,p in ipairs(blocked) do p[1][p[2]]=p[3] end
            print("equal +1",target,"zero solves, raster or patches")
        end
        local dims=c.Map(map)
        local visits=t.LiveEvidence(f,map,dims,id)
        assert(#visits.lives==1 and visits.lives[1].count==n)
        local base=m.peekFused(e,map)
        local patches=s.stats.patches
        local at={kind="at",sample=1,art=1,map=map,x=502,y=502,loading=false,eligible=true,
            restricted=false,missing=0,complete=true,nameplateMaxDistance="45",nameplateShowAll="1",
            nameplateShowEnemies="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemyMinus="1",
            nameplateShowOffscreen="1",rows={}}
        local shape,outline=g.Shape,g.Outline
        g.Shape=function() error("cursor raster") end
        g.Outline=function() error("cursor outline") end
        t.Add(f,at,n,1,45)
        m.resolveFused(e,map,"map")
        s.runAllJobs()
        local fresh=m.peekFused(e,map)
        assert(fresh.cursor==1 and fresh.E[125][125]==1)
        assert(base.paint==fresh.paint and base.outline==fresh.outline and patches==s.stats.patches)
        g.Shape,g.Outline=shape,outline
        local slot="fused:"..id..":"..map
        local key=id..":"..map
        local pinPlace={spots={{x=dims.w/2,y=dims.h/2,direct=true}},areas={}}
        s.places[key]=pinPlace
        s.answers["place:npc:"..key]={facts=f,rev=t.EvidenceRev(f,id,map),value=pinPlace}
        unit.x=502
        write(n+1)
        local after=t.LiveEvidence(f,map,dims,id,nil,nil,visits)
        assert(#after.lives==2 and visits.lives[1].count==n)
        assert(not s.stale[key],"admitted pin went stale")
        assert(not s.jobs[slot],"closed map started raster")
        m.resolveFused(e,map,"map")
        local j=s.jobs[slot]
        s.sliceEnd=0
        WC.Step(j,0)
        assert(j and s.jobs[slot]==j)
        local cancelled=s.stats.cancelled
        for i=2,49 do
            unit.x=502+i
            write(n+i)
            s.onRecord({kind="kill",npc=id,map=map},n+i,"player")
            m.resolveFused(e,map,"map")
            assert(s.jobs[slot]==j)
        end
        local peak,frames,first=0,0
        local patches=s.stats.patches
        for i=1,5000 do
            TICK(1/60,true)
            frames=i
            assert(s.stats.patches-patches<=1,"multiple patches")
            patches=s.stats.patches
            peak=math.max(peak,WC.WorkStats.live)
            if not s.jobs[slot] then
                first=first or frames
                local v,_,pending=m.resolveFused(e,map,"map")
                if not pending then assert(v.rev==t.EvidenceRev(f,id,map)); break end
            end
        end
        assert(not s.jobs[slot] and s.stats.cancelled==cancelled)
        assert(s.book.npcs[id].kills==48 and #f.sights[id][map].events==n+49)
        assert(s.stale[key],"excluded pin retained")
        assert(peak>0 and peak<=0.5,peak)
        assert(first and first<=6,first)
        assert(frames<=60,frames)
        assert(not c.LoadLog.jobError)
        print("fixed pass burst",49,"live peak",peak,"first",first,"frames",frames)
    """)


if __name__ == "__main__":
    direct()
    priority()
    ownership()
    find()
    live()
