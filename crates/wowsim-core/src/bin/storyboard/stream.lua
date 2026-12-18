local batches=...
local bank,seq,nextSlot={},0,1
local meter=WC.Kept("Link/Stream").meter
function meter:GetStringWidth()
    local _,b,c=self:GetText():byte(1,3)
    local i=(b-128)*64+c-128
    if i==0 then return 1 end
    if i==1 then return 256 end
    local path=self:GetFont()
    if path:sub(-7)=="Cal.ttf" then
        if i<259 then return 1+i-3 end
        return 1+({41,5,140,115})[i-258]
    end
    return 1+bank[tonumber(path:sub(-9,-5))][i-2]
end
StreamDescriptor={v=WC.Wire.Version,build="sim",generation=1,capacity=8192,next_slot=1,next_seq=1}
function StreamPlaying(path,prefix)
    return seq>0 and path==prefix..("s-%02d.wav"):format(seq)
end
function Stage()
    seq=seq+1
    for _,bytes in ipairs(batches[seq]) do
        bank[nextSlot]=bytes
        nextSlot=nextSlot+1
    end
end
function Delivered()
    local state=WC.Stream.State()
    assert(state.armed,state.reason or "stream never armed")
    return state.next_slot==nextSlot and not state.decoding
end
