local function reject(raw)
 assert(decode(packet(raw),5)=="reject")
end
for _,raw in ipairs({part(""),part("x",nil,0),part("x",nil,nil,0),part("x",1024),
 part("\1\0\1"),part("\3\0\1x"),part("\0\0\0"),part("\2\255\255x\2\0\1x"),part("\0\0\3\5\0\0"),part("\0\0\2x"),
 literal{keys="kind text",kind="notice",text="not a preview"},
 literal{keys="kind slot of steps",kind="act",slot="",of=1,steps={}}}) do reject(raw) end
cost=.1
local text="🐉 |Hitem:1|h"
local good=packet(record(0,{lead=2^53-1,detail=text}))
local state,v,n=decode(good,1)
assert(state=="done" and v[1].lead==2^53-1 and v[1].detail==text and n>1)
for i=6,254 do
 local state,v=decode(packet(record(i)),1)
 assert(state=="done" and v[1].slot=="c"..(i-5))
end
assert(decode(packet(nil,1,1,8),1)=="done")
for i,x in pairs({[1]="FSB1",[5]="\4",[9]="\2",[11]="\2",[13]="\2",[14]="\32\1",[16]="\4\1",[18]="\3\253"}) do
 assert(decode(checksum(good:sub(1,i-1)..x..good:sub(i+#x,-5)),1)=="reject")
end
for _,change in ipairs({{kind="unknown"},{slot="say"},{lead=2^53},{attempt=0},{revision=0},{phase=9},{tool=8},{event=4},{helpers=1}}) do reject(record(0,change)) end
for _,bad in ipairs({"\0","\127","\t","\192\128","\194\128","\237\160\128","\244\144\128\128","\255","\224\128\128","\240\128\128\128","\240\144","\195a"}) do reject(chat(bad)) end
for _,raw in ipairs({"\0","a"..record(),record(0,{lead=0}),record():sub(1,-2),record().."!",record():rep(2),record(0,{detail=("x"):rep(161)}),record(0,{caption=("x"):rep(113)}),record(0,{detail="\n"})}) do reject(raw) end
for _,n in ipairs({1020,1024}) do
 local raw=chat(("a"):rep(n-#chat("")))
 assert(#raw==n and decode(packet(raw,1,1,1,n>1020),1)=="done")
end
local function step(tool,status,label)
 return {keys="tool status secs label helper",tool=tool or 1,status=status or 2,secs=123,label=label or "x"}
end
local running=step(1,1)
local helper=step()
helper.helper={keys="id child",id=1,child=""}
for _,s in ipairs({step(0),step(8),step(1,0),running,step(1,4),{keys="tool",tool=1},step(6),helper}) do reject(record(0,{steps={s}})) end
for _,label in ipairs({"",("x"):rep(65),"\n","\255","\0"}) do reject(record(0,{steps={step(1,2,label)}})) end
for event=1,3 do
 local data=record(0,{detail="x",steps={step(1,event)},active=event==1 and 1 or 0,event=event})
 local status,v=decode(packet(data),5)
 assert(status=="done" and v[1].event==event and v[1].steps[1].status==event)
end
local nine,eight={},{}
for i=1,9 do nine[i]=step() end
for i=1,8 do eight[i]=running end
for _,change in ipairs({{detail="x",event=1},{detail="x",event=2,active=1,steps={running}},
 {thought=("x"):rep(141)},{thought="\237\160\128"},{thought="\n"},{steps=nine},{steps={step()},total=2},
 {steps={running},active=1,helpers=1},{steps={step(),running},active=1},{steps=eight,active=257,total=257}}) do reject(record(0,change)) end
