function ended(all)
 assert(#S.violations==0,S.violations[1])
 for _,e in ipairs(S.ended) do assert(e.times<=1 and (not all or e.times==1)) end
end
local function sent(before)
 local sends,confirms,looks=0,0,0
 for i=before+1,#S.calls do
  local name=S.calls[i].name
  if name=="PostItem" or name=="PostCommodity" then sends=sends+1
  elseif name=="ConfirmPostItem" or name=="ConfirmPostCommodity" then confirms=confirms+1
  elseif name=="look" then looks=looks+1 end
 end
 return sends,confirms,looks
end
function press(units)
 local state,before=S.outstanding(),#S.calls
 local previous=state and S.m.post.units
 local can=S.m.Can(2672,units,124,1)
 S.press(2672,units,124,1)
 local sends,confirms,looks=sent(before)
 local acted=sends+confirms+looks>0
 if can then assert(acted or not ready) else assert(not acted) end
 if state then
  assert(sends==0 and (confirms==0 or state=="warned" and units==previous))
 end
 if units==301 then assert(sends==0) end
end
function event(e,...)
 local state,before=S.outstanding(),#S.calls
 S.event(e,...)
 local sends,confirms=sent(before)
 assert(sends+confirms==0)
 if e=="AUCTION_HOUSE_CLOSED" then
  if state=="warned" then state=nil end
  assert(S.outstanding()==state)
  S.set("house",true)
 end
end
function closed()
 local before=#S.calls
 S.set("house",false)
 S.press(2672,20,124,1)
 local sends,confirms=sent(before)
 assert(sends+confirms==0)
 S.set("house",true)
end
local rank={sent=1,warned=2,confirmed=3,withdrawn=5,created=5,failed=5,unknown=5}
function post_history()
 local by,posts,confirmed={},0,0
 for _,t in ipairs(S.record) do
  if t.ev=="post" then
   local prev=by[t.post]
   if not prev and t.step=="sent" then posts=posts+1 end
   if t.step=="confirmed" then confirmed=confirmed+1 end
   local next=rank[t.step]
   assert(prev~=5 and (not next or next>(prev or 0)))
   by[t.post]=next or prev or 0
  end
 end
 local sends,confirms=sent(0)
 assert(posts==sends and confirmed==confirms)
end
local order={asked=1,quoted=2,sent=3,bought=4,bid=4,failed=4,unavailable=4,refused=4,cancelled=4,expired=4,closed=4,unknown=4}
function purchases()
 local by,prior={},false
 for _,t in ipairs(RECORD) do
  if t.ev=="buy" then
   local last=by[t.buy] or 0
   local step=order[t.step]
   assert(last~=4 and step>=last and not (last==3 and step==3))
   by[t.buy]=step
   if step==3 then prior=true end
  elseif t.ev=="bought" then assert(prior) end
 end
 for _,c in ipairs(CALLS) do
  if c.name=="Confirm" or c.name=="Bid" then
   assert(c.total and c.total<=c.gold and c.open and (c.name~="Bid" or c.ready))
  end
 end
 local b=M.Pending()
 if b and b.state=="sent" then assert(b.total and b.total<=GOLD) end
end
local function admitted(before,was,can)
 if can and READY then assert(#CALLS>before) else assert(#CALLS==before and M.Pending()==was) end
end
function buy(n,limit,expect,quiet)
 local before,was=#CALLS,M.Pending()
 local quote=M.Quote(4234,n)
 local can=M.Can(4234,n,quote or expect,limit) and (not quote or was.limit==limit and (not expect or quote==expect))
 M.Buy(4234,n,limit,nil,quiet,expect)
 admitted(before,was,can)
end
function listing(id,amount,bid)
 local before,was=#CALLS,M.Pending()
 local can=M.Can(6539,1,amount,amount,id)
 if bid then M.Bid(id,amount,6539,1200) else M.BuyListing(id,amount,6539) end
 admitted(before,was,can)
end
function closed_buy()
 local before=#CALLS
 OPEN=false
 M.Buy(4234,5,1000,nil,true,900)
 M.BuyListing(501,900,6539)
 M.Bid(501,400,6539,900)
 assert(#CALLS==before)
 OPEN=true
end

function same(a,b)
 for k,v in pairs(a) do if b[k]~=v then return false end end
 for k,v in pairs(b) do if a[k]~=v then return false end end
 return true
end
function matching(rows,pattern)
 local out={}
 for _,row in ipairs(rows) do
  local matches=true
  for k,v in pairs(pattern) do if row[k]~=v then matches=false break end end
  if matches then table.insert(out,row) end
 end
 return out
end
function column(rows,key)
 local out={}
 for i,row in ipairs(rows) do out[i]=assert(row[key]~=nil) and row[key] end
 return out
end
function names(rows) return column(rows,"name") end
function count(rows,value,key)
 local n=0
 for _,row in ipairs(rows) do
  if (key==false and row or row[key or "name"])==value then n=n+1 end
 end
 return n
end
