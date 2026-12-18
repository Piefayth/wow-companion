G.queue = Market.queue
G.queue.Connect(G.ah, G.open)
M = WC.PurchaseModel.New(G)
local event = M.Event
function M.Event(e, a, b)
    local result = event(e, a, b)
    G.queue.Event(e, a)
    return result
end
