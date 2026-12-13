local lv = WC.LiveValue
local bank, status = lv.BankItems()
local out = { copper=GetMoney(), bank=status, alts=WC.Alts and WC.Alts.List() or "unavailable" }
local mail, ids = {}, {}
if WC.Mail then
	local letters, more, at, state = WC.Mail.Letters()
	out.mail = { status=state, at=at, more=more, letters=letters and #letters }
	if WC.Mail.Open() then
		for _, letter in ipairs(letters or {}) do
			for slot=1, letter.attached and ATTACHMENTS_MAX_RECEIVE or 0 do
				local _, id, _, n = GetInboxItem(letter.index,slot)
				if id and n then mail[id] = (mail[id] or 0) + n end
			end
		end
	end
else out.mail = "unavailable" end
if not a.item then
	out.bags = WowCompanion_ExportText("bag contents")
	out.space = WowCompanion_ExportText("bags")
	out.attachments = mail
	if bank then
		out.bankItems = {}
		for id in pairs(bank) do out.bankItems[id] = lv.Holdings(id).bank.count end
	end
	return send(out)
end
if type(a.item) == "number" then ids[a.item] = true
else
	local cached = C_Item.GetItemInfoInstant(a.item)
	if cached then ids[cached] = true end
	local held, state = lv.HeldItems(bank)
	out.inventory = state
	for id in pairs(held) do ids[id] = true end
	for id in pairs(mail) do ids[id] = true end
end
out.items = {}
for id in pairs(ids) do
	local name = WC.ItemName(id)
	if type(a.item) == "number" or name:lower():find(a.item:lower(),1,true) then
		out.items[#out.items+1] = { id=id, name=name, here=lv.Holdings(id), characters=lv.Inventory(id), attachments=mail[id] }
	end
end
send(out)
