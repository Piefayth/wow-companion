X.search("Claimed")
S.sliceEnd=math.huge
X.work(function() return false end,function() end)
assert(not S.claimsReady() and S.searchWork())
for _,key in ipairs({"quest:777","npc:900","object:903"}) do
    assert(X.hits[key],key)
end
