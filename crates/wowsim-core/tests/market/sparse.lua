local present,lines={},{}
for _,i in ipairs(ids) do
 present[i]=true
 lines[#lines+1]=("%d\tItem %d\t%s\t%d\t%d"):format(i,i,i%2==0 and i%5 or "",i%60,i%3==0 and i or 0)
end
WowCompanionItems.data="\n"..table.concat(lines,"\n").."\n"
for i=0,ids[#ids]+2 do
 local name,quality,level,icon=WowCompanionItems.Get(i)
 if present[i] then
  assert(name=="Item "..i and quality==(i%2==0 and i%5 or nil) and level==i%60 and icon==(i%3==0 and i or nil),i)
 else
  assert(name==nil,i)
 end
end
