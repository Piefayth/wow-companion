local chunk = assert(loadstring(...))
local code = string.dump(chunk)
assert(code:sub(1, 5) == "\027Lua\081")
local endian, int, size, instruction = code:byte(7, 10)
local pos = 13
local function read(n)
    local v = 0
    for i = 1, n do
        v = 256 * v + code:byte(pos + (endian == 1 and n - i or i - 1))
    end
    pos = pos + n
    return v
end
-- Lua 5.1 stores the constant count after the source, line range, flags and instructions.
local source = read(size)
pos = pos + source + 2 * int + 4
local count = read(int)
pos = pos + instruction * count
chunk()
return read(int)
