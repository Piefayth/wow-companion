local count=0
for line in WowCompanionItems.data:gmatch("[^\n]+") do
 local id,name,q,l,i=line:match("^(%d+)\t([^\t]*)\t(%d*)\t(%d*)\t(%d+)$")
 assert(id,line)
 local n,quality,level,icon=WowCompanionItems.Get(tonumber(id))
 assert(n==name and quality==tonumber(q) and level==tonumber(l) and icon==(tonumber(i)~=0 and tonumber(i) or nil),id)
 count=count+1
end
assert(count>20000,count)
