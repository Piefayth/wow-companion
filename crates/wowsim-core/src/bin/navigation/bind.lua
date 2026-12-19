-- Keep all sibling spawns in the resolver, with the raw report map selected.
local C=HarvestChecklist
C.BookStore.entry=function(_,id) assert(current.npc==id) return current end
C.BookStore.sliceEnd=math.huge
C.BookStore.locations=function(e)
    local map=next(e.maps)
    return {{map=map,placed=C.BookStore.placeOf(e,map)}}
end
C.BookStore.nameIn=function(key) return key end
