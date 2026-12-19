local c = HarvestChecklist
local rewards = c.Claims.Item(271994).rewards
assert(#rewards == 4)
for _, r in ipairs(PROVIDED.itemSource.sources(271994) or {}) do
    assert(r.type ~= "reward", "a cached definition was presented as an observed reward")
end
c.BookStore.onRecord({kind="handin",src="npc",id=900,quest=96075,rewards={[271994]=1}},1,"c1")
local observed = assert(PROVIDED.itemSource.sources(271994))
assert(observed[1].quest == 96075 and observed[1].quantity == 1 and observed[1].character=="c1")
