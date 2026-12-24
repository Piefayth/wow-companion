PLAN = {{key="a",id=4234,name="Stock",q=1,p=100,post=true,link="item:4234",deposit=2}}
NOLOOKS = true
TAB(PAGE)
for _, fn in ipairs(PAGE.hooks.OnShow or {}) do fn(PAGE) end
local t, R = WC.AuctionBuying.Tool(), WC.Row
local selling = t.list:RowOf("selling").entry.dest.place
local row = selling.items(t)[1]
t.chosen = row.key
for i=1,5 do
    R.Action(row); R.Cant(row); R.IsDim(row); R.IsStop(row); R.PointerLit(row)
end
assert(#ASKED_LOOKS==0 and not row.ident and not row._mw)
POSTING = {link=row.e.link, made=9, total=11}
local post = selling.items(t)[1]
assert(post.right=="Posting 9 of 11" and post.rightSample==row.rightSample)
assert(post.rightSample==STYLE_MONEY(2^53-1))
POSTING = nil
local rested = {}
C_Timer.After = function(_, fn) rested[#rested+1] = fn end
t:Push(selling)
-- the selected row is asked for once the cursor has rested on it
assert(#ASKED_LOOKS==0 and #rested==1)
rested[1]()
assert(#ASKED_LOOKS==1)
for i=1,5 do
    row=t:Chosen()
    R.Action(row); R.Cant(row); R.IsDim(row); R.IsStop(row); t:Draw()
end
assert(#ASKED_LOOKS==1)
