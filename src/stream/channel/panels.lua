-- Panels stream independently of any running job, with
-- their page, the job whose page it is and the job that wrote the revision
-- (src/stream/mod.rs `panel`: 1, 7, 7)
assert(start(1,1)) calibrated()
local updates, lastRev = {}, 0
for seq=1,5 do
    play(true) play(true) drain(seq)
    local v = views[seq]
    assert(#views==seq and v.kind=="panel" and v.slot=="")
    assert(v.page==1 and v.job==7 and v.writer==7, "page "..tostring(v.page)..", job "..tostring(v.job)..", writer "..tostring(v.writer))
    if v.rev > lastRev then
        lastRev = v.rev
        updates[#updates+1] = v.body and #v.body.sections or 0
    end
    if seq<=3 then
        assert(updates[seq]==seq and #v.body.sections[1].entries[1].label==500)
    end
end
-- seq 4 was a duplicate snapshot (same revision), seq 5 cleared.
assert(#updates==4 and updates[4]==0 and clears==0)
