WowCompanionLinkDB.stream={generation=1,spent=floor}
local wrong=ad(3,3)
wrong.v=2
assert(not WC.Stream.Join(wrong,1) and WC.Stream.State().reason=="unavailable")
assert(not WC.Stream.Join(ad(2,2),2) and WC.Stream.State().reason=="spent")
assert(WC.Stream.Join(ad(3,3),3)) calibrated()
play(true) play(true) drain(3)
assert(#binds==1 and #views==1 and views[1].text=="new draft")
assert(WowCompanionLinkDB.stream.spent==3 and WC.Stream.State().next_slot==4)
local incompatible=ad(4,4)
incompatible.v=2
assert(not WC.Stream.Join(incompatible,4))
WC.Send("COMPANION_HEARD",true)
assert(not WC.Stream.State().armed and WC.Stream.State().reason=="unavailable")
