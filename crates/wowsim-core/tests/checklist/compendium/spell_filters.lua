local r = S.Get(1)
assert(r.id == 1 and r.kinds == 55 and r.seen and r.passive and #r.casters == 2)
assert(S.Get(4).kinds == 1 and S.Get(55).kinds == 2 and S.Get(55).seen)
assert(not S.Get(99999) and not S.Get(11).seen)
local c = S.OfCreature(20)
assert(#c == 3 and c[1].spell == 1 and c[2].spell == 4 and c[3].spell == 55)
assert(c[1].start == 1 and c[1].cast == 2 and c[1].aura == 3 and c[1].total == 6)
assert(c[1].isAura and not c[2].isAura and c[3].isAura)
assert(S.CastersOf(1)[1].npc == 10 and S.CastersOf(55)[1].total == 8)
assert(S.ItemsOf(1)[2] == 101 and S.OfItem(100)[2] == 2)
assert(S.TalentsOf(6)[1].rank == 2 and S.TalentsOf(3)[1].tree == 40)
local c = HarvestChecklist
CompendiumProfessions.Recipes[6] = {"Hidden"}
CompendiumProfessions.RecipeTrainers = CompendiumProfessions.RecipeTrainers or {}
CompendiumProfessions.RecipeTrainers[6] = {1}
local function expect(result,ids)
    assert(result.count==#ids,result.count)
    local wanted={}
    for _,id in ipairs(ids) do wanted[id]=true end
    for i=2,result.count+1 do
        local id=result.items[i].spell
        assert(wanted[id],id)
        wanted[id]=nil
    end
end
local results = search("client", "AlPhA")
assert(results.count == 3 and results.items[2].spell == 2 and results.items[3].spell == 3)
assert(search("all", "[50%]").count == 1 and search("all", "missing").count == 0)
expect(search("client"),{1,2,3,4,6,8,10,11,55})
expect(search("all","alpha"),{1})
expect(search("all"),{1,4,6,55})
expect(search("spell"),{1,4,6})
expect(search("aura"),{1,55})
expect(search("all",nil,"monster"),{1,4,55})
for key,ids in pairs({spell={1,2,3,4,6,8,10,11},aura={1,2,3,55},talent={1,3,6,8},
                      class={1,3},profession={2,3},item={1,2,8},monster={1,4,55}}) do
    expect(search("client",nil,key),ids)
end
c.SpellRecent.evidence[99999]={kinds=1,seen=true}
c.SpellRecent.revision=1
expect(search("all"),{1,4,6,55,99999})
expect(search("all",nil,"monster"),{1,4,55,99999})
r.items[1] = 0
S.Get(3).skillLines[1] = 0
assert(S.ItemsOf(1)[1] == 100 and S.Get(3).skillLines[1] == 20)
