local c=HarvestChecklist
local warmed=false
WC.StartupMark=function(k)
 if k=="Compendium warm" then
  assert(c.BookStore.claimsReady() and c.BookIndex.built)
  assert(not c.BookIndex.namesDone, "search catalogue must stay lazy while nobody is searching")
  warmed=true
 end
end
c.Read()
for i=1,12000 do
 for _,f in ipairs(FRAMES) do if f:IsShown() and f.scripts.OnUpdate then f.scripts.OnUpdate(f,0.05) end end
 if warmed then break end
end
assert(warmed, "Background stopped before Compendium warm")
c.BookIndex.search("copper")
c.BookStore.wake()
for i=1,12000 do
 for _,f in ipairs(FRAMES) do if f:IsShown() and f.scripts.OnUpdate then f.scripts.OnUpdate(f,0.05) end end
 if c.BookIndex.namesDone and c.BookIndex.built then
  for id,r in pairs(CompendiumProfessions.Recipes) do assert((c.BookIndex.ix.entries["recipe:"..id] ~= nil) == (c.BookIndex.recipeWitness(id) ~= nil),r[1]) end
  return "Empty journal, closed Compendium: warmed lazily, then indexed items/recipes on first search in "..i.." frames"
 end
end
error("Search catalogue did not build on demand")
