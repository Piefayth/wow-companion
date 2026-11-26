-- Taking an errand's items out of the mail (WCMailTake), at a mailbox the
-- player opened, as a press: one of each item on the errand's carry list
-- (done = { have = { items } }) not yet in the bags, nothing else. One
-- attachment at a time, waiting for it to land before the next. The inbox
-- shows at most 50 mails; when what is wanted is past them, the inbox is asked
-- again as soon as the server allows.
--   WCMailTake(errandID)
local E = WC.Errands
local job -- { want = { id = true }, took, waiting = id, since, refresh }
local open = false

local f = CreateFrame("Frame")
f:RegisterEvent("MAIL_SHOW")
f:RegisterEvent("MAIL_CLOSED")
f:Hide()

local function finish(why)
	local j = job
	job = nil
	f:Hide()
	local left = {}
	for id in pairs(j.want) do
		if (C_Item.GetItemCount(id) or 0) == 0 then left[#left + 1] = C_Item.GetItemNameByID(id) or ("item " .. id) end
	end
	WC.Say(("Mail: took %d.%s%s"):format(j.took, why and (" " .. why) or "",
		#left > 0 and (" Not in the mail: " .. table.concat(left, ", ") .. ".") or ""))
	E.Show()
end

local function freeSlots()
	local n = 0
	for b = 0, 4 do n = n + (C_Container.GetContainerNumFreeSlots(b) or 0) end
	return n
end

local at = 0
f:SetScript("OnUpdate", function(_, dt)
	at = at + dt
	if at < 0.25 or not job then return end
	at = 0
	local j = job
	if not open then return finish("The mailbox closed.") end
	if j.waiting then
		if (C_Item.GetItemCount(j.waiting) or 0) > 0 or GetTime() - j.since > 3 then j.waiting = nil end
		return
	end
	if freeSlots() == 0 then return finish("Your bags are full.") end
	local shown, total = GetInboxNumItems()
	for i = 1, shown do
		for a = 1, ATTACHMENTS_MAX_RECEIVE do
			local _, id = GetInboxItem(i, a)
			if id and j.want[id] and (C_Item.GetItemCount(id) or 0) == 0 then
				TakeInboxItem(i, a)
				j.took, j.waiting, j.since, j.refreshes = j.took + 1, id, GetTime(), 0
				return
			end
		end
	end
	-- nothing wanted in the shown mails: more past them, once the server lets us ask
	-- (twice found nothing new: what is left is not in the mail)
	if total > shown and (j.refreshes or 0) < 2 then
		if not j.told then j.told = true WC.Say("Mail: waiting for the server to show the mail past the first 50.") end
		if C_Mail.CanCheckInbox() and GetTime() - (j.refresh or 0) > 5 then
			j.refresh, j.refreshes = GetTime(), (j.refreshes or 0) + 1
			CheckInbox()
		end
		return
	end
	finish()
end)
f:SetScript("OnEvent", function(_, event) open = event == "MAIL_SHOW" end)

function WCMailTake(errandID)
	local e
	for _, x in ipairs(E.List()) do if x.id == errandID then e = x end end
	local list = e and e.done.have and e.done.have.items
	if not list then return WC.Say("Mail: no errand " .. tostring(errandID) .. " with a list to carry.") end
	if not open then return WC.Say("Mail: open a mailbox first.") end
	if job then return end
	job = { want = {}, took = 0 }
	for _, id in ipairs(list) do job.want[id] = true end
	f:Show()
end
