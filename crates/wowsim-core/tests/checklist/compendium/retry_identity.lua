local f=HarvestChecklist.BookIndex;local original=HarvestChecklist.BookStore.applyClaim
 HarvestChecklist.BookStore.applyClaim('object',990002,{windows={},offers={},takes={},points={[1414]={{x=125,y=10},{x=350,y=30}}}})
 HarvestChecklist.BookStore.applyClaim=function(kind,id,raw,prev,pause)
  if id~=990002 or not prev then return original(kind,id,raw,prev,pause) end
  local function replace()
   original(kind,id,{windows={},offers={},takes={},points={[87]={{x=1,y=1}}}})
   pause()
  end
  return original(kind,id,raw,prev,replace)
 end
