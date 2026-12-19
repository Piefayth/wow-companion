local calls=C.LoadLog.lookups or 0
C.Spells.Each=function() error("spell scan") end
X.search("newmatch")
S.wake()
for i=1,5000 do
    tick()
    if X.built and not X.job then break end
end
assert(X.built and X.n==0 and C.LoadLog.lookups==calls+1)
for i=1,100 do
    C.Find.Set(X.ix,"item:"..(850000+i),{name={"elsewhere"}})
    X.search("newmatch")
    assert(not X.job)
end
C.Find.Set(X.ix,"item:888888",{name={"newmatcher"}})
for i=1,10 do tick() if not X.job then break end end
assert(X.n==1 and X.hits["item:888888"] and C.LoadLog.lookups==calls+1)
C.Find.Remove(X.ix,"item:888888")
for i=1,10 do tick() if not X.job then break end end
assert(X.n==0 and C.LoadLog.lookups==calls+1)
print("one lookup, incremental additions and removals")
