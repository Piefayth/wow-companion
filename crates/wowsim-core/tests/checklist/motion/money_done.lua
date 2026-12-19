local errs = {}
local coin = { 2 }
local tool = { Draw = function() end }
local row = WC.MoneyRow(tool, "price", "Unit price", 500, function() end, coin, {
    validate = function(i, n, to)
        local ok = n and (i == 1 or n < 100) and to > 0
        errs[i] = not ok or nil
        return ok
    end,
    done = function(i) errs[i] = nil end,
})
row.widget.onCell(2)
CHANGE_FN("999")
assert(errs[2] == true, "validation error not recorded")
DONE_FN()
assert(errs[2] == nil, "transient MoneyRow error not cleared on Escape/done")
