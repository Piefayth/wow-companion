WC.Link.Handle("activity", function(v) views[#views+1]=v end)
drain(3)
assert(#views==1)
mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=6}
t=t+.11 frames[2]:OnUpdate(.11)
t=t+.03 frames[2]:OnUpdate(.03)
assert(not WC.Stream.State().armed)
