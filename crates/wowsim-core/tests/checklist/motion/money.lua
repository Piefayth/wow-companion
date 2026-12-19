WC = {
    Style = { Money = function(c) return tostring(c) .. "c" end, Count = tostring },
    Mouse = function() return true end,
    CanType = function() return true end,
    ToolType = function(_, _, _, ch, _, done) CHANGE_FN, DONE_FN = ch, done end,
}
