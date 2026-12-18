"""Exercise the actual terrain publisher with journal writes at its suspension points.
Inputs are controlled cell ranks. Grid rasterization and real multi-cell visits are
tested separately in wowsim-core's Checklist tests. No test hooks ship in the addon.
"""
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import luagame
from wowsim.compendium import install_stage
DIR=Path(__file__).resolve().parents[1]/'addon/Harvest_Checklist'

def world(checklist=None):
    lua=luagame.runtime()
    lua.execute('Harvest={};HarvestChecklist={};HarvestDB={chunks={},seq=0}')
    lua.execute((DIR.parent/"Harvest/Model.lua").read_text(encoding="utf-8-sig"))
    install_stage(lua)
    for name in ('Game','Grid','Sources','Records','Checkpoint'):
        lua.execute((DIR/(name+'.lua')).read_text(encoding='utf-8-sig'))
    lua.execute((checklist or DIR/'Checklist.lua').read_text(encoding='utf-8-sig')+'\nTEST_SEE,TEST_FINISH=see,finish')
    for name in ("Places","Creatures"):
        lua.execute((DIR/(name+".lua")).read_text(encoding="utf-8-sig"))
    lua.execute(FIXTURE)
    return lua

FIXTURE=r"""
local c=HarvestChecklist;local g=c.Grid
c.Game.MapSize=function()return 5287.49951171875,3525 end
local m=c.Map(1411);local n=m.rows*m.cols
local map,wall,floorCell=1411,17,2*m.cols+2
local function xy(cell)
 return (cell%m.cols+.5)*g.CELL, (math.floor(cell/m.cols)+.5)*g.CELL
end
-- Script which single cell a point covers; reduce visits independently of the addon.
local raw,part,heights={},{},{}
local current,stamp=0,0
g.Visit=function(_,_,_,plate,fn)fn(plate.cell,plate.mask)end
local function tag(gen,cell)
 if gen==0 then return 'unknown' end
 if cell==floorCell then return 'floors' end
 if (cell+gen)%13==0 then return 'unknown' end
 local k=(cell+gen*3)%23
 if k<3 then return 'ground' elseif k==3 then return 'water' elseif k==4 then return 'high'
 elseif k<8 then return 'unreachable' elseif k<11 then return 'other' elseif k==11 then return 'anonymous'
 else return 'none' end
end
local function off(t)
 return (t=='anonymous' or t=='other') and 'elsewhere' or ((t=='none' or t=='unreachable') and t or nil)
end
function visit(cell,mask,time,z)
 local x,y=xy(cell);local old=raw[cell]
 if mask==0 then
  if not old or time<old then raw[cell]=time end
  part[cell]=nil
  if not old and not off(tag(current,cell)) then stamp=stamp+1 end
 elseif not old then part[cell]=part[cell] and bit.band(part[cell],mask) or mask end
 local plate={cell=cell,mask=mask,reach=45,friendly=true,enemies=true,minor=true,all=true,offscreen=true}
 if z then heights[#heights+1]={x=x,y=y,z=z,time=time} end
 TEST_SEE(map,x/m.w*1000,y/m.h*1000,plate,time,z,0)
end
function initial()
 for cell=1,n-1,11 do visit(cell,cell%2==0 and 0 or 3,500+cell) end
 visit(floorCell,0,1000,0)
end
function job(gen)
 local f={best={},elsewhere={},levels={},floors={}}
 local unknown={}
 for cell=0,n-1 do
  local t=tag(gen,cell)
  if t=='unknown' then unknown[cell]=true;f.best[cell]=3
  elseif t=='ground' then f.best[cell]=1
  elseif t=='water' then f.best[cell]=2
  elseif t=='high' or t=='floors' then f.best[cell]=1;f.levels[cell]=true
   if t=='floors' then local x,y=xy(cell);f.floors[cell]={{e=x,s=y,z=0,r=1},{e=x,s=y,z=100,r=1},{e=x,s=y,z=200,r=1}} end
  elseif t=='other' then f.elsewhere[cell]=77
  elseif t=='anonymous' then f.elsewhere[cell]=false
  elseif t=='unreachable' then f.best[cell]=3 end
 end
 return {m=m,map=map,found=f,unknown=unknown,partial=gen%2==1}
end
function verify()
 assert(c.ClearStamp(map)==stamp,'stamp: '..c.ClearStamp(map)..' vs '..stamp)
 local full,vis,clear,none,other,wet=c.Whole(map),c.Visited(map),c.Clear(map),c.Off(map),c.Elsewhere(map),c.Swim(map)
 local s=c.Stores();local rw,rv=s.whole[map] or {},s.visited[map] or {}
 assert(s.reads[map]==(current>0 and (current%2==1 and 'partial' or 'read') or nil),'read state')
 for cell=0,n-1 do
  local t=tag(current,cell);local o=off(t)
  assert(rw[cell]==raw[cell] and rv[cell]==part[cell],'lost raw visit')
  assert((s.clear[map] or {})[cell]==(raw[cell] and true or nil),'terrain entered raw clear set')
  assert(full[cell]==(not o and raw[cell] or nil) and vis[cell]==(not o and part[cell] or nil),'walked/partial')
  assert(clear[cell]==((o or raw[cell]) and true or nil) and none[cell]==o and wet[cell]==(t=='water' and true or nil),'mask')
  if t=='anonymous' then assert(other[cell]==false) else assert(other[cell]==(t=='other' and 77 or nil)) end
  local lv=c.Level(map,cell)
  if t=='high' then assert(lv and not next(lv)) elseif t=='floors' then
   local x,y=xy(cell);local left,when=0,0
   for _,z in ipairs({0,100,200}) do
    local hit
    for _,p in ipairs(heights)do
     if math.sqrt((x-p.x)^2+(y-p.y)^2+(z-p.z)^2)+math.sqrt(m.w^2+m.h^2)/2000+1+.05<=25.6 then hit=p.time;break end
    end
    if not hit then left=left+1 else when=math.max(hit,when) end
   end
   assert(lv and lv.total==3 and lv.left==left and lv.when==(left==0 and when or nil),'floor')
  else assert(not lv) end
 end
 for _,v in ipairs({full,vis,clear,none,other,wet})do for k in pairs(v)do assert(k>=0 and k<n)end end
end
function exercise()
 initial();verify()
 for gen=1,3 do
  local j=job(gen);local phase,i='cells',0
  local notified,injected=0,false
  c.OnSeen(function()if current==gen then notified=notified+1;verify() end end)
  local function count(_,nextPhase)
   phase=nextPhase
   if phase=='publish masked map' then verify();current=gen;stamp=stamp+1 end
  end
  TEST_FINISH(j,function()
   i=i+1
   if i==math.floor(n/2) then
    for _,k in ipairs({0,1,wall,n-5,n-1})do visit(k,3,2000);visit(k,4,2010);visit(k,0,1500);visit(k,0,1400) end
    verify()
   elseif phase=='replay walked floors' and i==n+2 then injected=true;visit(floorCell,0,3000,100);visit(floorCell,0,3001,200);verify() end
  end,count)
  assert(notified==1 and injected);verify()
 end
 return n
end
"""
# Exercise the public scheduler, not just the private overlay publisher.
PUBLIC = r"""
local c=HarvestChecklist;local g=c.Grid; local a,b=17,18
local waiting={}
WC.WorkStats=WC.WorkStats or {}
WC.Background=function(f) waiting[f]=true end
WC.Schedule=function(s) waiting[type(s)=="table" and s.step or s]=true end
local function tick()
 local f=next(waiting); if not f then return false end
 if f(debugprofilestop()+10000) then waiting[f]=nil end
 return true
end
local function drain() for i=1,100 do if not tick() then return end end;error("terrain did not settle") end
c.Read();drain();assert(c.Ready())
c.Game.MapSize=function()return 100,100 end
c.Game.MapOrigin=function()return 9,0,0 end
g.Trusted=function()return false end
local function seed(x,z,t)TEST_SEE(a,x,100,{cell=0,mask=0},t,z,0)end
local handles,rasters=0,0;local block,fail
c.Sources={HasGround=function()return true end,Reach=function(_,pts)
 handles=handles+1
 local h={id=handles,got={}}
 for _,p in ipairs(pts) do
  if p.z==100 then h.got[2],h.got[3]=true,true elseif p.z==101 then h.got[3]=true elseif p.z==200 then h.got[4]=true end
 end
 h.Step=function() if fail then return nil end;return true end
 return h
end,Ground=function(_,_,_,h)
 if block then block=false;return true end
 rasters=rasters+1
 return h
end}
g.Tiles=function(_,_,_,fn)fn(0,0,function()end)end
g.Ground=function(_,_,_,h,_,_,_,_,_,_,out)
 out.best[0]=1;out.best[1]=h.got[2] and 1 or 3;out.best[2]=h.got[3] and 1 or 3;out.best[3]=h.got[4] and 1 or 3
end
local function check(map,two,three,four)
 assert(c.Stores().reads[map]=="read")
 assert((not c.Off(map)[1])==two and (not c.Off(map)[2])==three and (four==nil or (not c.Off(map)[3])==four))
end
-- The first completed map has only the fixed component. The neighboring map
-- is suspended in its tile loop when a new island and its downhill exit appear.
c.Walk(a);drain();check(a,false,false)
block=true;c.Walk(b);tick();assert(c.Stores().reads[b]=="reading")
seed(100,100,10);assert(c.Stores().reads[a]=="checking");drain()
check(a,true,true,false);check(b,true,true,false)
local rendered=rasters;seed(800,0,12);drain()
assert(rasters==rendered,"redundant raster for a seed on known ground")
-- Earlier seed on the same floor band (|101-100|<=2) replaces the band; a distinct floor (z=200) is retained alongside it.
seed(100,101,5);drain();check(a,false,true,false);check(b,false,true,false)
seed(100,200,8);drain();check(a,false,true,true);check(b,false,true,true)
fail=true;seed(500,100,20);drain()
assert(c.Stores().reads[a]=="partial" and not c.Stores().terrain[a] and not c.Stores().terrain[b])
fail=false;c.Walk(a);c.Walk(b);drain();check(a,true,true,true);check(b,true,true,true)
return handles,rasters
"""
if __name__=='__main__':
    print('Terrain publication: every cell, floor and raw journal fact through three changing generations, including live commits:',world().eval('exercise')())
    print("public terrain: update during build, neighboring maps, no-op seed, replacement, unreadable and recovery:",world().execute(PUBLIC))
