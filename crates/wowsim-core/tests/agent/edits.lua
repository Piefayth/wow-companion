local seq=0
local path="WowCompanion/Style.lua"
local function edit(text,args,extra,due)
 seq=seq+1
 SENT={}
 local a=args or {}
 a.previous=a.previous or (WCPreview and WCPreview.id or "none")
 a.build=a.build or "stamp"
 if not a.lease then a.holder=a.holder or "A" end
 a.preview=tostring(seq)
 a.changes=text and {{path=path,text=text,installed=STYLE}} or {}
 if extra then table.insert(a.changes,extra) end
 receive{kind="ask",key="k",due=due or 2000,dev_load=a}
 if #SENT==0 then return end
 local r=SENT[1]
 assert(#SENT==1 and r.kind=="answer" and r.key=="k")
 return r.ok,r.text
end
local old=WC.Style
local ok,msg=edit(NEW)
assert(ok and msg==path and WC.Style==old)
local n,v=PAGE_DRAWS()
assert(n=="new 0.5" and v=="new field")
WC.Style.Remember("kept")
assert(old.remembered=="kept")
for _,args in ipairs({{holder="B"},{lease=30},{build="stale"},{previous="none"},{holder="B",restore=true}}) do
 assert(not edit("RAN=true",args) and not RAN and WC.Style.NEW=="new field")
end
ok,msg=edit(nil,{restore=true})
assert(ok and starts(msg,"RESTORED:") and PAGE_DRAWS()=="old 1" and not select(2,PAGE_DRAWS()))
for _,x in ipairs({{"WowCompanion/Invalid.lua","invalid ="},{"WowCompanion_Travel/Plan.lua",""}}) do
 assert(not edit("RAN=true",nil,{path=x[1],text=x[2],installed=""}) and not RAN)
end
DID={}
local counter="WowCompanion_Counter/AuctionCounter.lua"
ok,msg=edit(nil,nil,{path=counter,text=COUNTER,installed=""})
assert(ok and msg==counter)
local function macro() WC.Counter.Post() end
macro()
assert(table.concat(DID)=="act")
DID={}
WC.AsAgent(assert(loadstring("pcall(WC.Counter.Post) WC.Counter.Act()",WC.AGENT_CHUNK.."test")))
assert(#DID==0)
WC.Counter.Act()
assert(#DID==0)
ok,msg=edit(NEW,nil,{path="WowCompanion/Private.lua",text="local _, ns = ...\nns.x = 1\n",installed=""})
assert(not ok and PAGE_DRAWS()=="old 1" and contains(msg,"x1 Interface\\AddOns\\WowCompanion\\Private.lua:2:") and contains(msg,"private table"),msg)
HELD="the player is in a fight"
ok,msg=edit("RAN=true")
assert(not ok and msg==HELD and not RAN)
HELD=nil
assert(edit("RAN=true",nil,nil,999)==nil and #SENT==0 and not RAN)
msg=receive{kind="ask",key="k",due=2000,dev_load={previous=WCPreview.id,holder="A",preview="broken",build="stamp",changes={{path=path,text="error('apply')",installed="error('undo')"}}}}
assert(contains(msg,"RELOAD REQUIRED") and contains(msg,"undo"))
ok,msg=edit("RAN=true")
assert(not ok and contains(msg,"RELOAD REQUIRED") and not RAN)
