S.commodity(20,{{450,1}},true)
local ours=S.look(20)
local sent=#S.calls
AGENT=true
local joined,alone=S.look(20),S.look(21)
AGENT=false
for _,n in ipairs({joined,alone}) do assert(S.ended[n].times==1 and contains(S.ended[n].text,"refused")) end
assert(#S.calls==sent)
AGENT=true
S.m.Stale(20)
assert(#S.calls==sent)
AGENT=false
S.answer("COMMODITY_SEARCH_RESULTS_UPDATED",20)
assert(S.ended[ours].times==0 and #S.calls==sent+1)
S.commodity(20,{{500,1}},true)
S.answer("COMMODITY_SEARCH_RESULTS_UPDATED",20)
local e=S.ended[ours]
assert(e.times==1 and e.look.rows[1].each==500)
assert(S.ended[joined].times==1 and #S.calls==sent+1)
