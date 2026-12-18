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
