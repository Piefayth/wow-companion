local function bookSet() local pl = WowCompanionCompendium.BookNav:Top().place return pl.set or pl.kind end
local doors = {}
for _, r in ipairs(R.items()) do
    if r.dest then doors[#doors+1] = r end
end
for i, name in ipairs({"Test Zone","Session","Browse","Recent"}) do
    assert(doors[i].name==name, doors[i].name)
end
U.cross.Plain(doors[1])
assert(WowCompanionCompendium.BookNav:Top().place.id=="list:zone:"..MAP)
U.pop()
assert(bookSet()=="home")
