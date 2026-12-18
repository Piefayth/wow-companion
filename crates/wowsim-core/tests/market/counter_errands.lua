local E = { Where = function() return nil end } WC.Errands = E
local fixtures = { { id = 1, text = 'a list', done = { bought = { items = { 2318, 2319 }, got = { [2318] = true } } } },
{ id = 2, text = 'one item', done = { bought = { item = 4234, count = 5, got = 2 } } },
{ id = 4, text = 'post the leather', done = { posted = { item = 2318, count = 4, got = 1, each = 100, length = 2 } }, failed = { why = 'house busy', at = 0 } },
{ id = 3, text = 'no purchase', done = { visit = { npc = 5 } } } } function E.List() return fixtures end
function E.Get(id) for _,e in ipairs(E.List()) do if e.id == id then return e end end end function E.Pressing(e) PRESSING = e.id end
