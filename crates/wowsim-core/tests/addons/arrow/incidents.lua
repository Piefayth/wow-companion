hooks.OnHide()
local now=100; local id={}; local dest='A'; local issue;local hand,face=1,0;local blanks=0
WC.Arrow.Display=function() return id end
WC.Arrow.Observation=function()
 return id,dest,issue,blanks,{now,issue or 'route',hand,face,1,100,200,7,0,2,nil,'request',1,99,205,20,0}
end
local function run(n) for i=1,n do now=now+.2;hooks.OnUpdate(nil,.2) end end
local db=WCArrowIncidents
run(40000);assert(#db.clips==0)
issue='no verified crossing route';hand=nil;run(40000)
assert(#db.clips==1 and db.total==1)
local a=db.clips[1];assert(a.cause==issue and #a.rows>=49 and #a.rows<=51 and a.ended=='complete')
assert(a.rows[1][1]<a.trigger and a.rows[#a.rows][1]>a.trigger+4.5 and a.rows[#a.rows][2]==issue)
local t=a.rows[1][1]
id={};dest='B';issue=nil;hand=1;run(1); face=2;hand=-1;run(1)
assert(db.total==1,'facing change mistaken for turn')
hand=2;run(1);assert(db.total==2 and db.clips[2].cause=='bearing changed >90 degrees' and #db.clips[2].rows==3)
hooks.OnHide();assert(db.clips[2].ended=='route ended')
run(1);blanks=4;run(1);assert(db.clips[3].cause=='steering gap between samples')
run(31);SlashCmdList.WCNAVMARK();id={};dest='C';run(1);assert(db.total==3,'mark crossed trips')
for i=1,12 do SlashCmdList.WCNAVMARK();run(32) end
assert(db.total==15 and #db.clips==6 and db.clips[1].id==10 and a.rows[1][1]==t)
for _,c in ipairs(db.clips) do assert(c.destination=='C' and c.cause=='player mark' and #c.rows<=51) end
