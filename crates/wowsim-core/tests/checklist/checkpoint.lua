local C = HarvestChecklist
C.Game.MapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. tostring(m) } end
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
C.journal.before = HarvestDB.seq
C.journal.liveSeq = HarvestDB.seq
C.Read()
for i = 1, 50000 do
    TICK(0.05, true)
    if C.LoadLog.read.ended then break end
end
assert(C.LoadLog.read and C.LoadLog.read.ended, "checkpoint fold did not finish")
for i = 1, 5000 do
    TICK(0.05, true)
    if HarvestChecklistDB and HarvestChecklistDB.checkpoint then break end
end
local cp = assert(HarvestChecklistDB and HarvestChecklistDB.checkpoint, "checkpoint not written")
local function ser(v, out)
    local t = type(v)
    if t == "string" then out[#out + 1] = string.format("%q", v)
    elseif t == "number" or t == "boolean" then out[#out + 1] = tostring(v)
    elseif t == "table" then
        out[#out + 1] = "{"
        for k, val in pairs(v) do
            if type(k) == "string" then
                out[#out + 1] = "[" .. string.format("%q", k) .. "]="
            else
                out[#out + 1] = "[" .. tostring(k) .. "]="
            end
            ser(val, out)
            out[#out + 1] = ","
        end
        out[#out + 1] = "}"
    end
end
local out = { "HarvestChecklistDB = { checkpoint = " }
ser(cp, out)
out[#out + 1] = " }\n"
CP_LUA = table.concat(out)
