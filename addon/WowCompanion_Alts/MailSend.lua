-- Mailing items to one of your characters as a press (WCMailSend), at a mailbox the player
-- opened: each press sends one mail of whole stacks, as many as it holds, of the items given,
-- leaving at least each item's number in the bags. The mail is counted as on its way to the
-- receiver (WC.Alts.Sending) as it goes.
--   WCMailSend("Bank", { [4304] = 120, [4291] = 0 })   -- keep 120 Thick Leather, no Silken Thread
local A = WC.Alts
local open, busy = false, false

local f = CreateFrame("Frame")
f:RegisterEvent("MAIL_SHOW")
f:RegisterEvent("MAIL_CLOSED")
f:RegisterEvent("MAIL_SEND_SUCCESS")
f:RegisterEvent("MAIL_FAILED")
f:SetScript("OnEvent", function(_, event)
	if event == "MAIL_SHOW" then open = true
	elseif event == "MAIL_CLOSED" then open, busy = false, false
	else busy = false end
end)

-- The stacks to send: bag, slot, count, smallest first, leaving at least keep[id] in the bags.
local function stacks(keep)
	local by = {}
	for bag = 0, 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local x = C_Container.GetContainerItemInfo(bag, slot)
			if x and keep[x.itemID] and not x.isLocked and not x.isBound then
				by[x.itemID] = by[x.itemID] or {}
				table.insert(by[x.itemID], { bag = bag, slot = slot, n = x.stackCount, id = x.itemID })
			end
		end
	end
	local out = {}
	for id, list in pairs(by) do
		local left = 0
		for _, s in ipairs(list) do left = left + s.n end
		table.sort(list, function(a, b) return a.n < b.n end)
		for _, s in ipairs(list) do
			if left - s.n >= keep[id] then out[#out + 1] = s left = left - s.n end
		end
	end
	return out
end

function WCMailSend(to, keep)
	if not open then return WC.Say("Mail: open a mailbox first.") end
	if busy then return WC.Say("Mail: the last mail is still sending.") end
	local all = stacks(keep)
	if #all == 0 then return WC.Say("Mail: nothing left to send to " .. to .. ".") end
	local sent, names = 0, {}
	for i = 1, ATTACHMENTS_MAX_SEND do
		local s = all[sent + 1]
		if not s then break end
		if not HasSendMailItem(i) then
			C_Container.PickupContainerItem(s.bag, s.slot)
			ClickSendMailItemButton(i)
			if CursorHasItem() then ClearCursor() break end
			sent = sent + 1
			names[s.id] = (names[s.id] or 0) + s.n
		end
	end
	if sent == 0 then return WC.Say("Mail: no room to attach anything.") end
	local said = {}
	for id, n in pairs(names) do said[#said + 1] = n .. " " .. (C_Item.GetItemNameByID(id) or ("item " .. id)) end
	busy = true
	A.Sending(to)
	SendMail(to, said[1], "")
	local more = #all - sent
	WC.Say(("Mail to %s: %s.%s"):format(to, table.concat(said, ", "),
		more > 0 and (" %d stacks more: press again."):format(more) or " That's everything."))
end
