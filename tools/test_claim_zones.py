"""Late map answers: published book, search, geometry and pending work vs full packed records."""
from pathlib import Path as P
import sys,time
sys.path.insert(0,str(P(__file__).resolve().parent))
import harness_compendium as b
L,_=b.setup(71309,chunks=[],packs=True);g=L.globals();c=g.HarvestChecklist
g.STAGE=0
L.execute("""local c=HarvestChecklist;local r=c.Game;local orig=r.MapInfo
local rect=r.MapRect
Q={};local function count(k)Q[k]=(Q[k] or 0)+1 end
r.MapInfo=function(m) count('info:'..m)
 if m==213 or m==279 then return nil end -- actual 71309 client; no source-map lookup is needed
 if m==1414 or m==1415 then if STAGE==0 then return {mapID=m} end;return {mapID=m,mapType=2,name='wide'} end
 if m==MAP then return orig(m) end;return {mapID=m,mapType=3,name='zone'..m} end
r.MapAt=function(m,x,y) count('at:'..m..':'..x..':'..y)
 if STAGE==1 and x<.5 then return nil end
 return x<.5 and {mapID=MAP,mapType=3} or {mapID=m,mapType=2} end
r.MapRect=function(m,on) count('rect:'..on);if STAGE==2 then return 0,0,0,0 end; return .1,.9,0,1 end
local vendor=table.concat({'Test Vendor','','','','','','','merchant','1414,250,400','','','1','','','','',''},'\t')
CompendiumEGLink.npc[900011]=vendor;CompendiumEGLink.npc[900012]=vendor
function step()for _,fr in ipairs(FRAMES) do if fr:IsShown() and fr.scripts.OnUpdate then fr.scripts.OnUpdate(fr,.05) end end end
function drain()
 local x=HarvestChecklist.BookIndex; for i=1,90000 do step()
 if x.built and x.qh>x.qt then
   if not WC.Kept('Background').runner:IsShown() then return i end
 end end;error('work did not drain') end
function timer()local t=TIMERS;TIMERS={};for _,f in ipairs(t)do f()end;return drain() end
PUBLISHED=0;local apply=c.BookStore.applyClaim;c.BookStore.applyClaim=function(...)PUBLISHED=PUBLISHED+1;return apply(...)end
c.Read();drain();assert(c.LoadLog.pendingClaimZones>0 and not c.BookIndex.claimsMarked)
""")
bk=c.BookStore.catalogue;e=bk.npcs[900011];f=c.BookIndex
print('entries waiting on initial missing map data',c.LoadLog.pendingClaimZones,flush=True)
beta={11318:(213,4),11319:(213,1),11320:(213,3),3630:(279,2),3631:(279,2),3632:(279,8),
      3633:(279,3),3634:(279,4),3638:(279,1),3641:(279,1),3655:(279,1)}
for id,(m,kills) in beta.items():
 dt=c.Claims.Drops(id);reports=dt.betaReports
 assert len(reports)==1 and (reports[1].map,reports[1].kills)==(m,kills)
 assert m not in bk.npcs[id].maps and m not in dt.cells and m not in dt.maps
 assert any(row.right==f'{kills} killed' and str(m) in row.name for row in c.BookLootModel.dropSourceRows(dt,'src').values())
assert not g.Q['info:213'] and not g.Q['info:279']
assert c.Claims.Npc(900011).points[1414][1].x==250 and e.maps[1414]==0
g.Q=L.table();g.PUBLISHED=0;t=time.perf_counter_ns();g.timer();print('unchanged retry',dict(g.Q.items()),g.PUBLISHED,(time.perf_counter_ns()-t)/1e6,flush=True);assert g.PUBLISHED==0 and dict(g.Q.items())=={'info:1414':1,'info:1415':1}
L.execute("""local c=HarvestChecklist;local f=c.BookIndex;local bk=c.BookStore.catalogue;local e=bk.npcs[900011]
function resolved(entry)
 local p,pending=c.BookStore.placeOf(entry,MAP)
 if pending then c.BookStore.wake();drain();p,pending=c.BookStore.placeOf(entry,MAP) end
 assert(not pending);return p
end
assert(not c.BookStore.book.npcs[900011] and not resolved(e) and #HarvestChecklist.BookStore.othersAt(e,MAP)==0)
START_HERE=c.BookListModel.nearestAll().repair.here
f.search("test zone");OLD_QUERY=f.job;assert(OLD_QUERY)
c.BookStore.onRecord({kind='unit',npc=900012,map=88},10,'tester');assert(not bk.npcs[900012].unseen)
-- A revised claim stops depending on the old point and must never be resurrected by its pending bucket.
local other={points={[1415]={{x=901,y=300}}},windows={},offers={},takes={}}
HarvestChecklist.BookStore.applyClaim('object',990001,other)
HarvestChecklist.BookStore.applyClaim('object',990001,{points={[99]={{x=1,y=2}}},windows={},offers={},takes={}})
""")
# Supersede a subscription while its projector is suspended between points.
L.execute("""local f=HarvestChecklist.BookIndex;local original=HarvestChecklist.BookStore.applyClaim
 HarvestChecklist.BookStore.applyClaim('object',990002,{windows={},offers={},takes={},points={[1414]={{x=125,y=10},{x=350,y=30}}}})
 HarvestChecklist.BookStore.applyClaim=function(kind,id,raw,prev,pause)
  if id~=990002 or not prev then return original(kind,id,raw,prev,pause) end
  local function replace()
   original(kind,id,{windows={},offers={},takes={},points={[87]={{x=1,y=1}}}})
   pause()
  end
  return original(kind,id,raw,prev,replace)
 end""")
for stage in (1,2,3):
 g.STAGE=stage;g.PUBLISHED=0;g.Q=L.table();g.timer();print('stage',stage,'pending',c.LoadLog.pendingClaimZones,'rebound',g.PUBLISHED,flush=True)
L.execute("""local c=HarvestChecklist;local f=c.BookIndex;local bk=c.BookStore.catalogue;local e=bk.npcs[900011]
assert(c.LoadLog.pendingClaimZones==0 and f.claimsMarked)
assert(e.maps[MAP]==0 and not e.maps[1414] and e.claims.points[MAP] and c.Claims.Npc(900011).points[1414])
assert(resolved(e) and #HarvestChecklist.BookStore.othersAt(e,MAP)==1)
assert(c.BookListModel.nearestAll().repair.here>START_HERE)
-- (the words asked are matched against the index as it is now: asked again, or not matched yet)
assert(f.job and f.job.text=="test zone" and (f.job~=OLD_QUERY or not f.job.m))
assert(f.ix.entries['npc:900011'].has.test and f.ix.entries['npc:900011'].has.zone)
assert(bk.npcs[900012].maps[88]==10 and bk.npcs[900012].maps[MAP]==0 and bk.npcs[900012].claims.points[MAP])
assert(bk.objects[990001].maps[99] and not bk.objects[990001].maps[1415])
assert(bk.objects[990002].maps[87] and not bk.objects[990002].maps[1414])
Q={};PUBLISHED=0;timer();assert(next(Q)==nil and PUBLISHED==0)
""")
# Independent geometric projection starting from the two packed data providers, never the production decoder or projection.
def fields(s):return [list(map(int,v.split(','))) for v in (s or '').split(';') if v]
def xy(m,x,y):
 return (7,(x/1000-.1)/.8*1000,y/1000*1000) if m in (1414,1415) and x<500 else (m,x,y)
def val(x):return round(x,7)
def points(t):return sorted((m,val(p.x),val(p.y)) for m,ps in t.items() for p in ps.values())
allids=set()
for kind,src,rows in [('npc',g.CompendiumEGLink.npc,bk.npcs),('object',g.CompendiumEGLink.object,bk.objects)]:
 ids=set(src.keys())|(set(g.CompendiumDropTables.mob.keys()) if kind=='npc' else set())
 for id in ids:
  e=rows[id]
  raw=(c.Claims.Npc if kind=="npc" else c.Claims.Object)(id)
  if not c.Claims.Present(raw):
   assert e is None, (kind,id)
   continue
  assert e is not None,(kind,id)
  v=e.claims;ms=set();allids.add((kind,id))
  row=src[id].split('\t') if src[id] else ['']*17
  for k,idx in ([('points',8),('died',15)] if kind=='npc' else [('points',3),('near',8)]):
   want=sorted((m,val(x),val(y)) for m,x,y in (xy(*p) for p in fields(row[idx])))
   assert points(v[k])==want,(kind,id,k);ms.update(z[0] for z in want)
  if kind=='npc' and (dr:=g.CompendiumDropTables.mob[id]):
   raw=dr.split('\t');counts=dict(fields(raw[7]));cells=[]
   for m,idx,n in fields(raw[6]):
    x,y=20*(idx//50),20*(idx%50);to=xy(m,x+10,y+10)[0]
    if to!=m:x0=(x/1000-.1)/.8*1000;x1=((x+20)/1000-.1)/.8*1000
    else:x0,x1=x,x+20
    cells.append((to,val(x0),val(y),val(x1),val(y+20),n))
   present={r[0] for r in cells}
   got=sorted((m,val(p.x0),val(p.y0),val(p.x1),val(p.y1),p.kills) for m,ps in v.drops.cells.items() for p in ps.values())
   assert sorted(cells)==got and counts==dict(v.drops.maps.items()),id
   ms.update(counts);ms.update(present)
  if id==900012:ms.add(88)
  assert ms==set(e.maps.keys()),(id,ms,dict(e.maps.items()))
print('independent full geometry, zones, counts and observations:',len(allids),flush=True)


# Rebuild every posting from the final book. Recheck quick-pick memberships without its memo.
L.execute("""local c=HarvestChecklist;local f,b=c.BookIndex,c.Book;local bk=c.BookStore.catalogue
local fresh=c.Find.Catalogue(c.Claims.ItemIds(),c.Recipes,c.Sources.ItemNames(),function()end,f.recipeWitness)
for _,set in ipairs({bk.npcs,bk.objects}) do for id,e in pairs(set) do
 local k=b.KindOf(e)
 if k then
  c.Find.Set(fresh,(e.npc and "npc:" or "object:")..id,f.fields(e))
 end
 for _,pick in ipairs(f.PICKS) do
  local want="no"
  if pick.sells or pick.riding then
   want=f.answers(e,pick)
  elseif pick.services then
   for _,service in ipairs(b.Services(e)) do if pick.services[service] then want="yes" end end
  elseif b.Holds(e,pick.of) then
   if not pick.fact then want="yes" else
   local v=b.Fact(e,pick.fact);if v==nil then v=b.Claimed(e,pick.fact) end
   want=v==nil and "unchecked" or v==pick.want and "yes" or "no" end
  end
  assert((f.ans[e] and f.ans[e][pick.key] or "no")==want)
 end
end end
local function eq(a,b)
 if type(a)~="table" then return a==b end
 if type(b)~="table" then return false end
 for k,v in pairs(a) do if not eq(v,b[k]) then return false end end
 for k in pairs(b) do if a[k]==nil then return false end end
 return true
end
assert(eq(fresh,f.ix))
""")

# A newer source can actually supply a position using the same numeric ID.
# Only that current claim may wait for a live map answer, then reproject.
L.execute("""local c=HarvestChecklist;local f=c.BookIndex;local r=c.Game
local claim={windows={},offers={},takes={},points={[213]={{x=250,y=400}}}}
c.Claims.cache.object[990003]=claim
local e=c.BookStore.applyClaim('object',990003,claim)
assert(c.LoadLog.pendingClaimZones==1)
local info=r.MapInfo;r.MapInfo=function(m)if m==213 then return {mapID=m,mapType=2} end;return info(m) end
c.BookStore.wake();timer();assert(c.LoadLog.pendingClaimZones==0 and e.maps[MAP] and not e.maps[213])
assert(c.Claims.Drops(11318).betaReports[1].kills==4 and not c.BookStore.catalogue.npcs[11318].maps[MAP])
""")
