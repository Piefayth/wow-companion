local c=HarvestChecklist
local b,k=c.Book,c.Checkpoint
local book=b.Facts()
for i=1,2048 do
    b.Add(book,{kind="jump",from=1,fx=2,fy=3,map=7,x=4,y=5,spell=i,ago=3,load=1},i,"c1")
end
assert(book.travel.c1.count==2048)
local encode,decode=0,0
local function check(name,blocks)
    local bytes=0
    for id,page in pairs(blocks) do
        if page[1] then assert(#page<=b.TRAVEL_PAGE) end
        local start=cpu()
        local blob=k.Encode(name,id,page,1,1)
        local mid=cpu()
        assert(k.Decode(name,id,blob))
        encode,decode=math.max(encode,mid-start),math.max(decode,cpu()-mid)
        bytes=math.max(bytes,#blob)
    end
    return bytes
end
local travel=check("book.travel",book.travel)
assert(travel<8192)
return travel,encode,decode
