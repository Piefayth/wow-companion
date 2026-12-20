assert(listener == WC.KeptFrame("HarvestChecklist/SpellRecent"))
assert(oldListener ~= listener:GetScript("OnEvent") and H.size==4)
CompendiumSpells.mine = {schema=1,byNpc={[4]={[133]={1,2,3}}},bySpell={[133]={{4,6}}}}
local tile=recentEffects()
assert(tile.right=="4" and #C.BookSpellModel.catalogue().rows==0)
WC.SLICE=3
local peak, total, frames = 0, 0, 0
function measured(label,fn)
    local w0 = WORK_INSTRUCTIONS()
    fn()
    local w = WORK_INSTRUCTIONS() - w0
    peak = math.max(peak, w)
    total = total + w
    frames = frames + 1
end
function frame() TICK(1/60,true) end
function settle(what)
    for i=1,2000 do
        measured(what,frame)
        if not UI.model.waiting and not FX.job then return end
    end
    error("never settled " .. what)
end
measured("recent",function() UI.push(tile.dest.place) end)
assert(UI.model.chip=="recent" and UI.model.count==4)
measured("open",function() UI.setFilter("all") end)
settle("All")
local total = 31176
local extras = {}
for _,v in ipairs(H.Recent()) do
    if not C.Spells.Get(v.spell) then
        total = total + 1
        extras[v.spell] = v.kind=="cast" and "spell" or "aura"
    end
end
local clientTotal = total
total = #C.BookSpellModel.catalogue().extra
for id in pairs(CompendiumSpells.shipped.spells) do
    if FX.spellSeen(id) then total=total+1 end
end
assert(UI.model.chip=="all" and UI.model.count==total, UI.model.count)
assert(not find(UI.model.items,"spell:68") and find(UI.model.items,"spell:133"))
local all=UI.model.items
assert(#all==total+1 and all[1].kind=="field" and not all[2].entries)
for i=3,#all do
    local a,b=all[i-1],all[i]
    local x,y=C.Find.Lower(a.name),C.Find.Lower(b.name)
    assert(x<y or x==y and a.spell<b.spell)
end
local chips=UI.model.chips
assert(#chips==5 and chips[1].name=="Recent 4")
-- An error inside Store.press must not leak press state into later background cold reads.
local pressOk = pcall(C.BookStore.press, function() error("boom") end)
assert(not pressOk and not C.BookStore.sliceLeft(), "Store.press leaked slice state after error")
local bgCo = coroutine.create(function() C.BookStore.pace(true); return "decoded" end)
C.BookStore.setSliceEnd(debugprofilestop() + 10)
local bgOk, bgRes = coroutine.resume(bgCo)
C.BookStore.setSliceEnd(0)
assert(bgOk and bgRes == "decoded" and coroutine.status(bgCo) == "dead", "background cold read yielded after failed press")

-- Another reader waiting on a shared spell slot is still notified when a press finishes it inline,
-- including under restored-checkpoint model jobs without falsely bumping the consuming reader's revision.
local peerNotified = false
local peer = C.BookStore.mount(function(kind) if kind == "list" then peerNotified = true end end)
local peerRev = peer.revision
C.BookListModel.prepare({ place = C.BookPlaces.spells(), filter = "spell" }, nil, peer)
assert(not peerNotified)
for _,chip in ipairs(chips) do
    local k=chip.key
    local tx = k == "spell" and C.JournalTx() or nil
    local wasRestored = tx and tx.restored
    if tx then tx.restored = true end
    measured(k,function() UI.setFilter(k) end)
    if tx then tx.restored = wasRestored end
    assert(not UI.model.waiting, "expected first-frame spell chip " .. k)
    if k == "spell" then
        assert(peerNotified and peer.revision == peerRev + 1, "shared spell slot failed to notify waiting peer reader")
        peer.close()
    end
    settle(k)
    local n=0
    if k=="recent" then n=4
    elseif k=="client" then
        n=clientTotal
        assert(find(UI.model.items,"spell:68") and find(UI.model.items,"spell:9743"))
    else
        for _,r in ipairs(C.BookSpellModel.catalogue().rows) do
            local live=H.evidence[r.id]
            if FX.spellSeen(r.id) and (k=="all" or bit.band(bit.bor(r.kinds,live and live.kinds or 0),C.Spells.Kinds[k])~=0) then n=n+1 end
        end
        for _,kind in pairs(extras) do if k=="all" or k==kind then n=n+1 end end
    end
    assert(UI.model.count==n and UI.model.chip==k,k.." "..tostring(UI.model.count))
end
UI.setFilter("all")
local search=WowCompanionCompendium.BookList.painted()[1]
search:GetScript("OnClick")(search,"LeftButton")
local box=UI.editor.box
for _,q in ipairs({"DNT","Test"}) do
    measured(q,function() box:SetText(q) box:GetScript("OnTextChanged")(box) end)
    settle(q)
    assert(UI.model.count==0 and WowCompanionCompendium.BookList.items()[2].note=="No matching spells. Change the filter or search.")
    assert(not WowCompanionCompendium.BookMap.isShown())
end
for _,q in ipairs({"f","fire","Fireball"}) do
    measured(q,function() box:SetText(q) box:GetScript("OnTextChanged")(box) end)
end
settle("Fireball")
assert(UI.model.count>0 and UI.model.count<31176 and find(UI.model.items,"spell:133") and not FX.asked())
box:GetScript("OnEnterPressed")(box)
UI.editor.clear()
assert(UI.model.items==all)
UI.setFilter("recent")
send("UNIT_SPELLCAST_SUCCEEDED","target",nil,120)
TICK(.6,true)
assert(UI.model.items[2].dest.place.key=="spell:120" and UI.model.items[2].right:find("cast"))
UI.pop()
for _,query in ipairs({"Fireball","f"}) do
    measured("Home "..query,function() FX.search(query) WowCompanionCompendium.BookRedraw() end)
    settle("Home "..query)
    assert(FX.query==query and FX.n>0)
    if query=="Fireball" then assert(find(UI.model.items,"spell:133")) end
end
FX.search("")
SPELL_WORK = { peak_frame = peak, total_work = total, frames = frames }
