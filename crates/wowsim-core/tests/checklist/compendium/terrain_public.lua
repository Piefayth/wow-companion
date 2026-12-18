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
