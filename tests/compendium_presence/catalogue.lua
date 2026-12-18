local c=HarvestChecklist
local ix=c.Find.Catalogue(c.Claims.ItemIds(),c.Sources.Professions().Recipes,c.Sources.ItemNames())
for _,id in ipairs(DIRECT) do
    assert(ix.entries["item:"..id].texts[1].text==(WowCompanionItems.Get(id) or "Item "..id),id)
end
local p=CompendiumProfessions
local function has(id,item)
    for _,v in pairs(p.RecipePatterns[id]) do if v==item then return true end end
end
assert(has(9957,7994) and not has(9957,274491) and has(1294289,274491))
assert(p.RecipeNotices[13240][2] and not p.RecipeNotices[3372])
assert(p.RecipeNoticeSource:match("/24315281$"))
