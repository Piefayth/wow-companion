-- Taking an errand's items out of the mail (WCMailTake), at a mailbox the
-- player opened, as a press: one of each item on the errand's carry list
-- (done = { have = { items } }) not yet in the bags, nothing else, through
-- Market's mail loop (WC.Mail.Collect).
--   WCMailTake(errandID)
local E = WC.Errands

function WCMailTake(errandID)
	local e
	for _, x in ipairs(E.List()) do if x.id == errandID then e = x end end
	local list = e and e.done.have and e.done.have.items
	if not list then return WC.Say("Mail: no errand " .. tostring(errandID) .. " with a list to carry.") end
	local want = {}
	for _, id in ipairs(list) do want[id] = true end
	WC.Mail.Collect(function(_, it) return it ~= nil and want[it.id] and (C_Item.GetItemCount(it.id) or 0) == 0 end, function()
		local left = {}
		for id in pairs(want) do
			if (C_Item.GetItemCount(id) or 0) == 0 then left[#left + 1] = C_Item.GetItemNameByID(id) or ("item " .. id) end
		end
		if #left > 0 then WC.Say("Not in the mail: " .. table.concat(left, ", ") .. ".") end
		E.Changed()
	end, nil, true)
end
