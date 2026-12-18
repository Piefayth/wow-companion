local S = WC.Style
local function offer(expect, macro, revision)
    return S.Terms({ident="item", mouseToken=revision}, {words="Buy", expect=expect, macro=macro})
end
assert(S.Same(offer(1, "", 2), offer(1, "", 2)))
assert(not S.Same(offer(false), offer(nil)))
assert(not S.Same(offer("a|b", "c"), offer("a", "b|c")))
assert(not S.Same(offer(1, "", 2), offer(1, "", 3)))
