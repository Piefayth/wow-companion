local data=...
StreamDescriptor=data[1]
StreamDescriptor.build="sim"
local cal,bank,seq,nextSlot=data[2],{},0,StreamDescriptor.next_slot
local meter=WC.Kept("Link/Stream").meter
function meter:GetStringWidth()
 local _,b,c=self:GetText():byte(1,3)
 local path=self:GetFont()
 local widths=path:sub(-7)=="Cal.ttf" and cal or bank[tonumber(path:sub(-9,-5))]
 return widths[(b-128)*64+c-127]
end
function StreamPlaying(path,prefix)
 return seq>0 and path==prefix..("s-%02d.wav"):format(seq)
end
function Stage()
 local batch=Pending
 seq=batch[1]
 for slot,widths in pairs(batch[2]) do
  bank[tonumber(slot)]=widths
  nextSlot=nextSlot+1
 end
end
function Delivered()
 local state=WC.Stream.State()
 assert(state.armed,state.reason or "stream not armed")
 return state.next_slot==nextSlot and not state.decoding
end
function Active()
 local p=WowCompanionPanelsDB.panels[""]
 assert(p.open)
 return p.history[p.active].spec
end
