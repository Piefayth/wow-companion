local source,name=unpack(...)
local chunk=assert(loadstring(source,"@"..name))
local code=string.dump(chunk)
assert(code:sub(1,5)=="\27Lua\81")
local endian,int,size,instr=code:byte(7,10)
local function number(at,n)
    local v=0
    for i=1,n do v=v*256+code:byte(at+(endian==1 and n-i+1 or i)) end
    return v
end
local at=12+size+number(12,size)+2*int+4
at=at+int+number(at,int)*instr
assert(number(at,int)<262143,name)
debug.counter()
local before=debug.instructions()
chunk()
assert(debug.instructions()>before)
debug.counter(false)
