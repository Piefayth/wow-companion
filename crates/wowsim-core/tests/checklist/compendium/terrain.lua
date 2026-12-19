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
