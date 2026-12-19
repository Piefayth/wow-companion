local function bytes(n,k)
 local s=""
 repeat s=string.char(n%256)..s n=math.floor(n/256) until n==0 and #s>=(k or 1)
 return s
end
local function short(n) return bytes(n,2) end
local function long(n) return bytes(n,4) end
local function value(v)
 if type(v)=="boolean" then return v and "\1" or "\0" end
 if type(v)=="number" then local b=bytes(v) return "\6"..string.char(#b)..b end
 if type(v)=="string" then return "\2"..short(#v)..v end
 local fields={}
 if v.keys then
  for k in v.keys:gmatch("%w+") do
   if v[k]~=nil then fields[#fields+1]=string.char(assert(keys[k]))..value(v[k]) end
  end
 else
  for i,x in ipairs(v) do fields[i]=value(x) end
 end
 return (v.keys and "\5" or "\4")..short(#fields)..table.concat(fields)
end
function part(edit,base,total,id)
 return long(id or 1024)..long(base or 0)..short(0)..short(total or #edit)..short(#edit)..edit
end
function literal(msg)
 local data=value(msg)
 return part("\0"..short(#data)..data)
end
function record(conv,changes)
 local slots={"","l1","l2","r1","r2","quick"}
 local slot=slots[(conv or 0)+1] or "c"..(conv-5)
 local event=changes and changes.event or 0
 local msg={keys="kind slot lead attempt round revision phase tool event active helpers total detail caption thought steps",
 kind="activity",slot=slot,lead=42,attempt=1,round=0,revision=1,phase=event==0 and 4 or 2,tool=event==0 and 0 or 1,event=event,
 active=0,helpers=0,total=changes and changes.steps and #changes.steps or 0,detail="",caption="Hi",thought="",steps={}}
 for k,v in pairs(changes or {}) do msg[k]=v end
 return literal(msg)
end
function chat(data)
 return literal{keys="kind slot lead attempt round revision text omitted",kind="draft",slot="",lead=42,attempt=1,round=0,revision=1,text=data,omitted=false}
end
function packet(raw,slot,seq,last,compress)
 slot=slot or 1
 last=last or slot
 raw=raw or record()
 if slot>1 then raw=long(slot*1024)..raw:sub(5) end
 local body=compress and zlib(raw) or raw
 return checksum("FSB2"..string.char((last>slot and 2 or 0)+(compress and 1 or 0))..long(1)..short(seq or 1)..short(slot)..short(last)..short(#raw)..short(#body)..body)
end
function batch()
 local data=""
 for i=0,5 do data=data..long(1024+#data)..record(i):sub(5) end
 return data
end
