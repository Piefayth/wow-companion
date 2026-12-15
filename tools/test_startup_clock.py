"""Startup diagnostics: a late first use is not a successful boot, nor a repeated login a new boot."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame

root = Path(__file__).resolve().parents[1]
lua = luagame.runtime()
lua.execute("""
t = 99; GetTimePreciseSec=function() return t end
frame={events={}}; CreateFrame=function() return frame end
function frame:RegisterEvent(e) self.events[e]=true end
function frame:UnregisterEvent(e) self.events[e]=nil end
C_AddOns={IsAddOnLoaded=function() return true end}
function frame:SetScript(k,f) self[k]=f end
function fire(e,name) if frame.events[e] then frame:OnEvent(e,name) end end
""")
# each run of Startup.lua here is a session of its own (a reload: WC made anew), never the file's second
# run in one session, which keeps its marks (WC.Kept)
lua.execute("WC = nil")
lua.execute((root / "addon/WowCompanion/Startup.lua").read_text())
lua.execute("""
WC.StartupDeclare("Journal folded", "Pack claims ready", "Item and recipe index ready",
 "Map/index awaiting zone data", "Map and index warm", "Search answered", "Walk map complete",
 "Auction orders published", "Auction names settled", "Route requested", "Route direction displayed")
WC.StartupWatch({start="PLAYER_ENTERING_WORLD", stop="Map and index warm", cutoff="Map/index awaiting zone data",
 label="World to map/index", cutoffLabel="World to map/index waiting"})
fire("ADDON_LOADED","Other"); assert(frame.events.ADDON_LOADED)
t=99.125; fire("ADDON_LOADED","WowCompanion")
t=100; fire("PLAYER_LOGIN"); fire("PLAYER_ENTERING_WORLD")
t=400; fire("PLAYER_ENTERING_WORLD"); WC.StartupMark("Search answered",3)
t=500; WC.StartupMark("Search answered",9)
t=100.01;frame:OnUpdate()
t=100.03;frame:OnUpdate()
t=100.07;frame:OnUpdate()
WC.StartupMark("Map and index warm",1411)
t=100.13;frame:OnUpdate()
assert(not frame.OnUpdate)
local s=WC.StartupText()
for _,v in ipairs({"4 frame intervals; over 16.7/33.3/50 ms: 3/2/1; worst 60.0 ms (interval 4, ending at 1.130)","ADDON_LOADED: 0.125","PLAYER_ENTERING_WORLD: 1.000","Search answered: 301.000 | 3","Walk map complete: not observed","Route requested: not observed","Route direction displayed: not observed"}) do assert(s:find(v,1,true),v) end
""")
# A withheld zone may never arrive. Stop sampling frames without converting that wait into readiness.
lua.execute("WC = nil")
lua.execute((root / "addon/WowCompanion/Startup.lua").read_text())
lua.execute("""
WC.StartupDeclare("Map/index awaiting zone data", "Map and index warm")
WC.StartupWatch({start="PLAYER_ENTERING_WORLD", stop="Map and index warm", cutoff="Map/index awaiting zone data",
 label="World to map/index", cutoffLabel="World to map/index waiting"})
t=101;fire("PLAYER_ENTERING_WORLD");WC.StartupMark("Map/index awaiting zone data",3)
t=101.02;frame:OnUpdate();assert(not frame.OnUpdate)
assert(WC.StartupText():find("Map and index warm: not observed",1,true))
WC.StartupMark("Map and index warm",7)
assert(WC.StartupText():find("World to map/index waiting: 1 frame intervals",1,true))
""")
# Without any registered watch, Core does not sample frames or hardcode downstream addons.
lua.execute("WC = nil")
lua.execute((root / "addon/WowCompanion/Startup.lua").read_text())
lua.execute("""
t=200; fire("PLAYER_ENTERING_WORLD")
assert(not frame.OnUpdate)
assert(not WC.StartupText():find("World to map/index", 1, true))
""")
print("One monotonic run; no fabricated first uses; first observed time retained")
# No observed creatures, while recipe data still needs indexing: an empty place/entry
# queue must not park the hidden book between its claims and static-data phases.
from wowsim import compendium as book
game, _ = book.setup(71309, chunks=[])
print(game.execute("""
local c=HarvestChecklist
local warmed=false
WC.StartupMark=function(k)
 if k=="Compendium warm" then
  assert(c.BookStore.claimsReady() and c.BookIndex.built)
  assert(not c.BookIndex.namesDone, "search catalogue must stay lazy while nobody is searching")
  warmed=true
 end
end
c.Read()
for i=1,12000 do
 for _,f in ipairs(FRAMES) do if f:IsShown() and f.scripts.OnUpdate then f.scripts.OnUpdate(f,0.05) end end
 if warmed then break end
end
assert(warmed, "Background stopped before Compendium warm")
c.BookIndex.search("copper")
c.BookStore.wake()
for i=1,12000 do
 for _,f in ipairs(FRAMES) do if f:IsShown() and f.scripts.OnUpdate then f.scripts.OnUpdate(f,0.05) end end
 if c.BookIndex.namesDone and c.BookIndex.built then
  for id,r in pairs(CompendiumProfessions.Recipes) do assert((c.BookIndex.ix.entries["recipe:"..id] ~= nil) == (c.BookIndex.recipeWitness(id) ~= nil),r[1]) end
  return "Empty journal, closed Compendium: warmed lazily, then indexed items/recipes on first search in "..i.." frames"
 end
end
error("Search catalogue did not build on demand")
"""))

# Sparse membership is derived, not evidence. Every full-pack answer must still
# match a fresh scan, including while another record has invalidated a row.
game, _ = book.setup(71309, chunks=[], packs=True)
print(game.execute("""
local c=HarvestChecklist; local f,b=c.BookIndex,c.Book
c.Read()
for i=1,60000 do
 for _,g in ipairs(FRAMES) do if g:IsShown() and g.scripts.OnUpdate then g.scripts.OnUpdate(g,.05) end end
 if f.built then break end
end
assert(f.built)
local matches,entries=0,0
for _,set in ipairs({c.BookStore.catalogue.npcs,c.BookStore.catalogue.objects}) do
 for _,e in pairs(set) do
  entries=entries+1
  for _,p in ipairs(f.PICKS) do
   local want="no"
   if p.services then
    for _,svc in ipairs(b.Services(e)) do if p.services[svc] then want="yes" end end
   elseif b.Holds(e,p.of) then
    local v=b.Fact(e,p.fact); if v==nil then v=b.Claimed(e,p.fact) end
    want=v==nil and "unchecked" or v==p.want and "yes" or "no"
   end
   if want~="no" then matches=matches+1 end
   assert((f.ans[e] and f.ans[e][p.key] or "no")==want,p.key)
  end
 end
end
local id=887777
local claim={windows={merchant=true},offers={},takes={}}
local e=c.BookStore.applyClaim("npc",id,claim)
local function changed(plus,unknown)
 f.mark(e);local got=c.BookListModel.nearestAll({e}).repair
 assert(got.all==plus and got.unchecked==unknown,"stale at unchanged player position")
end
changed(0,1);claim.repairs=true;changed(1,0);claim.repairs=false;changed(0,0)
e.facts={repair=true};changed(1,0);e.facts.repair=nil;claim.windows.merchant=nil;changed(0,0)
local rows=c.Sources.EGLink().npc
for i,value in ipairs({"0","1",""}) do
 local key=id+i; assert(rows[key]==nil)
 local fs={}; for col=1,17 do fs[col]="" end; fs[12]=value
 rows[key]=table.concat(fs,string.char(9))
 local r=c.Claims.Npc(key).repairs
 assert((i==1 and r==false) or (i==2 and r==true) or (i==3 and r==nil),"repair tri-state")
 rows[key]=nil
end
local oldInfo,oldSize=c.Game.MapInfo,c.Game.MapSize
c.Game.MapInfo=function() return nil end; c.Game.MapSize=function() return 0,0 end
assert(not c.Map(id))
c.Game.MapInfo=function() return {mapType=Enum.UIMapType.Zone} end
assert(not c.Map(id))
c.Game.MapSize=function() return 900,700 end; assert(c.Map(id).w==900)
c.Game.MapInfo,c.Game.MapSize=oldInfo,oldSize
return ("Full pack: %d entries, %d non-no answers agree with fresh scan; unknown/yes/no, service removal and late map info passed"):format(entries,matches)
"""))

# The false exits of a yielding decoder and the final live drain are both work.
# Advance a deterministic clock only inside the work being attributed.
game,_=book.setup(71309,chunks=[""])
print(game.execute(r'''
local c=HarvestChecklist
local now,job=0
debugprofilestop=function()return now end
GetTime=function()return now/1000 end
local sched=WC.Schedule
WC.Schedule=function(task,tier)
 if task and task.key=="journal" then job=task.step; return end
 return sched(task,tier)
end
local origSource=c.Checkpoint.Source
c.Checkpoint.Source=function(...)
 local args={...}
 local pause=args[6]
 for k=1,3 do
  now=now+2
  if k<3 then pause() end
 end
 return origSource(unpack(args))
end
local line=c.Records.Line
c.Records.Line=function(...) now=now+3;return line(...) end
local count=0;c.OnSeen(function()count=count+1;now=now+1 end)
c.Read()
HARVEST_ON({kind="session",time=12345,start="reload",character="me",schema=18},true)
for _=1,2 do now=now+10;assert(not job(now+2)) end
assert(not c.Ready() and count==0)
local calls=0
repeat now=now+10;calls=calls+1 until job(now+10)
assert(c.Ready())
local r=c.LoadLog.read
assert(r.work==10 and r.work+r.waitMS==r.wallMS and r.frames==2+calls and r.yields==r.frames-1,
 table.concat({calls,r.wallMS,r.work,r.waitMS,r.frames,r.yields},","))
assert(r.phases["journal identity"].ms==6 and r.phases["journal identity"].yields==2)
local sum=0;for _,p in pairs(r.phases) do sum=sum+p.waitMS end
assert(sum==r.waitMS and r.phases["journal identity"].waitMS==20 and r.phases["journal identity"].maxSliceMS==2)
assert(r.phases["live drain"].ms==3 and r.phases.publish.ms==1 and r.phases["checkpoint write"].ms==0 and r.maxMS==6,
 table.concat({r.phases["live drain"].ms,r.phases.publish.ms,r.phases["checkpoint write"].ms,r.maxMS},","))
return "Yielded identity, publication, checkpoint write and live drain all accounted; waits disjoint"
'''))
