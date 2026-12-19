local asked,shown,lines,numbers,applied={},{},{},{},{}
now,commands,acks=0,{},{}
local slots={"","l1"}
local deps={
 now=function() return now end,wall=function() return 1.79e12+now end,
 heard=function() return true end, store={},lines={},
 changed=function()
  for _,slot in ipairs(slots) do
   local _,work=m:Work(slot)
   if work then shown[table.concat(work.ids,",")]=work.ids end
  end
 end,
 command=function(verb,slot,id,done)
  if verb=="now" then acks[#acks+1]=done end
  commands[#commands+1]={id,verb=="now" and #acks or 0}
 end
}
m=WC.JobsModel.new(deps)
function numbered(msg)
 local slot=msg.slot
 numbers[slot]=(numbers[slot] or 0)+1
 msg.n=numbers[slot]
 lines[#lines+1]=msg
 return msg
end
function receive(msg)
 if msg.kind=="job" then m:Mail({msg}) return end
 local commit=m:Prepare(msg)
 if commit then
  commit()
  local key=msg.slot..":"..msg.n
  assert(not applied[key],key)
  applied[key]=true
 end
end
function choices(send)
 local ids={}
 for _,j in ipairs(m:Ordered()) do
  if not j.cancel and (send and j.state=="queued" and not j.sending and m:Running(j.slot)
   or not send and (j.state=="queued" or j.state=="hearing" or j.state=="running")) then
   ids[#ids+1]=j.id
  end
 end
 return ids
end
function press(id,send)
 if send then m:SendNow(id) else asked[id]=true m:CancelJob(id) end
end
function verify(jobs)
 local function check()
  local states={}
  for _,j in ipairs(jobs) do
   assert(m:Job(j.job).state==j.state,j.job)
   assert(j.state~="cancelled" or asked[j.job])
   states[j.job]=j.state
  end
  for _,slot in ipairs(slots) do
   assert(#m:Hearing(slot)==0 and not select(2,m:Work(slot)))
   for n=1,numbers[slot] or 0 do assert(applied[slot..":"..n]) end
  end
  for _,ids in pairs(shown) do
   local word=m:EndOf(ids)
   local ok=false
   for _,id in ipairs(ids) do
    ok=ok or states[id]==word or states[id]=="answered" and word=="too late"
   end
   assert(ok,word)
  end
 end
 check()
 m=WC.JobsModel.new(deps)
 m:Mail(jobs)
 for _,msg in ipairs(lines) do receive(msg) end
 check()
end
