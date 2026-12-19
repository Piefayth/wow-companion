local R, fight = WC.Row, false
WC.InCombat = function() return fight end
for _, kind in ipairs({"Door", "Thing", "Field", "Command", "Fact", "Block"}) do
    for _, terms in ipairs({{}, {wait=true}, {cant="Away"}, {cant="Away", wait=true},
            {secure=true}, {macro="/wave"}, {noCombat=true}, {secure=true, cant="Gold", wait=true}}) do
        terms.fn = function() error("evaluating a row executed its verb") end
        local function immutable(t)
            return setmetatable({}, {__index=t, __newindex=function() error("row read wrote a key") end})
        end
        local action = immutable(terms)
        local source = {action=action, key="test"}
        local row = immutable(R[kind](source))
        assert(source.kind == nil and row.kind == kind:lower())
        for _, combat in ipairs({false, true}) do
            fight = combat
            local cant = terms.cant or combat and (terms.noCombat or terms.secure or terms.macro) and "Fight" or nil
            local available = not cant and not terms.wait
            assert(R.Cant(row) == cant)
            assert(R.Action(row) == (available and action or nil))
            local dim = kind ~= "Thing" and (cant ~= nil or kind == "Command" and not available)
            assert(R.IsDim(row) == dim)
            assert(R.IsStop(row) == (kind ~= "Fact" and kind ~= "Block" and not dim))
            assert(R.PointerLit(row) == (kind == "Door" or kind == "Command"))
        end
    end
end
fight = true
for _, kind in ipairs({"search", "field", "area"}) do
    assert(R.Cant(R.Field {widget={type=kind}}) == "Fight")
end
assert(not R.Cant(R.Field {widget={type="slots"}}))
assert(not R.Action(R.Command {}) and R.IsDim(R.Command {}))
assert(not R.IsStop(R.Door {disabled=true}) and R.IsStop(R.Door {tone="dim"}))
assert(R.IsStop(R.Thing {disabled=true}))
local action = {words="Go"}
assert(R.Action(R.Command {disabled=true, action=action}) == action)
