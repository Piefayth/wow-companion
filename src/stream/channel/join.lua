WC.Strip={Post=function() error("unexpected resync") end}
assert(start(1,1)) calibrated() play(true) play(true)
for i=1,500 do
    tick()
    if WC.Stream.State().slot==2 then break end
end
assert(WC.Stream.State().slot==2 and #views==1)
assert(start(3,2) and start(3,2))
drain(1)
assert(#views==2 and WC.Stream.State().next_seq==2 and WC.Stream.State().next_slot==3)
