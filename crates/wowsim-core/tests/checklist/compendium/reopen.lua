local c=HarvestChecklist;local f,b=c.BookIndex,c.Book;local bk=c.BookStore.catalogue
local lists={}
f.each(function(e)
 local actual=f.answersOf(e)
 for _,pick in ipairs(f.PICKS) do
  local want="no"
  if pick.sells or pick.riding then
   want=f.answers(e,pick)
  elseif pick.services then
   for _,service in ipairs(b.Services(e)) do if pick.services[service] then want="yes" end end
  elseif b.Holds(e,pick.of) then
   if not pick.fact then want="yes" else
   local v=b.Fact(e,pick.fact);if v==nil then v=b.Claimed(e,pick.fact) end
   want=v==nil and "unchecked" or v==pick.want and "yes" or "no" end
  end
  assert((actual[pick.key] or "no")==want)
 end
 for map in pairs(e.maps) do
  lists[map]=lists[map] or f.forMap(map)
  assert(lists[map][e],c.BookFormat.keyOf(e).." on "..map)
 end
end,function() end)
