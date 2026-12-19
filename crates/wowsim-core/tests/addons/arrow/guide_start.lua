local s=HarvestChecklist.BookStore
GUIDE_SITE={spots={{x=454,y=556,direct=true}},areas={}}
s.places["3331:1454"]=GUIDE_SITE
s.answers["place:npc:3331:1454"]={facts=HarvestChecklist.Facts(),rev=1,value=GUIDE_SITE}
s.surfaces=function() return SURFACES end
s.visits=function() end
