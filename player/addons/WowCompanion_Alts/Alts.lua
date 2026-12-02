-- Every character's items and gold, as last seen on them: the bags at every change, the
-- bank while it is open, the inbox while the mailbox is open, gold at every change, and
-- mail one of them sent another (Blizzard's mail window or WCMailSend, MailSend.lua), on the
-- way until the receiver's inbox shows it.
-- Account wide (WowCompanionAltsDB.chars, keyed "First Last"). WC.Alts.Count(itemID) is
-- what plans and tooltips read; WowCompanion_AltsText(itemID) is the text for the strip.
WC.Saved("WowCompanion_Alts", "WowCompanionAltsDB")
local A = {}
WC.Alts = A

local BAGS = { 0, 1, 2, 3, 4, 5 }
local BANK = {}
for i = 1, 9 do BANK[#BANK + 1] = Enum.BagIndex["CharacterBankTab_" .. i] end
local IN_BAGS, IN_BANK = {}, {}
for _, b in ipairs(BAGS) do IN_BAGS[b] = true end
for _, b in ipairs(BANK) do IN_BANK[b] = true end
local secret = issecretvalue or function() return false end

local me
local function chars()
	WowCompanionAltsDB.chars = WowCompanionAltsDB.chars or {}
	return WowCompanionAltsDB.chars
end

-- Fills out with itemID -> count over the given bags.
local function scan(bags, out)
	wipe(out)
	for _, bag in ipairs(bags) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local id, n = info and info.itemID, info and info.stackCount
			if id and n and not secret(id) and not secret(n) then out[id] = (out[id] or 0) + n end
		end
	end
end

local function same(a, b)
	for id, n in pairs(a) do if b[id] ~= n then return false end end
	for id, n in pairs(b) do if a[id] ~= n then return false end end
	return true
end

-- Each mail on its way to c that the inbox now holds (same sender, same items and money)
-- leaves c.transit: from here the inbox counts it. Each inbox mail matches one at most.
local function arrived(c, inbox)
	if not c.transit then return end
	local used, keep = {}, {}
	for _, t in ipairs(c.transit) do
		local hit
		for i, m in ipairs(inbox) do
			if not used[i] and m.sender == t.from and m.money == (t.money or 0) and same(m.items, t.items) then hit = i break end
		end
		if hit then used[hit] = true else keep[#keep + 1] = t end
	end
	c.transit = #keep > 0 and keep or nil
end

local function readInbox(c)
	local out, soonest, now, inbox = {}, nil, time(), {}
	for i = 1, GetInboxNumItems() do
		local _, _, sender, _, money, _, daysLeft, itemCount = GetInboxHeaderInfo(i)
		local items = {}
		for a = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
			local _, id, _, n = GetInboxItem(i, a)
			if id and n then
				out[id] = (out[id] or 0) + n
				items[id] = (items[id] or 0) + n
			end
		end
		inbox[#inbox + 1] = { sender = sender, money = money or 0, items = items }
		if daysLeft and ((itemCount or 0) > 0 or (money or 0) > 0) then
			local at = now + math.floor(daysLeft * 86400)
			soonest = soonest and math.min(soonest, at) or at
		end
		if (money or 0) > 0 then c.mailMoney = (c.mailMoney or 0) + money end
	end
	c.mail, c.mailAt, c.mailExpires = out, now, soonest
	arrived(c, inbox)
end

-- The character of ours a mail is addressed to ("First" or "First-Realm"), or nil.
local function addressee(to)
	local first, realm = to:match("^%s*([^%-%s]+)%-?(%S*)")
	if not first then return end
	first, realm = first:lower(), realm ~= "" and realm:gsub("%s", ""):lower() or nil
	for name, c in pairs(chars()) do
		if c ~= me and name:match("^%S+"):lower() == first
			and (realm and (c.realm or ""):gsub("%s", ""):lower() == realm or not realm and c.realm == GetRealmName()) then
			return c
		end
	end
end

-- What a mail being sent to one of ours carries, read as it sends (Blizzard's Send button,
-- or WCMailSend just before its SendMail); it reaches the receiver at MAIL_SEND_SUCCESS and
-- is dropped at MAIL_FAILED.
local sending
function A.Sending(to)
	local c = addressee(to or "")
	if not c then sending = nil return end
	local items, any = {}, false
	for a = 1, ATTACHMENTS_MAX_SEND or 12 do
		if HasSendMailItem(a) then
			local _, id, _, n = GetSendMailItem(a)
			if id and n then items[id] = (items[id] or 0) + n any = true end
		end
	end
	local money = GetSendMailMoney() or 0
	sending = (any or money > 0) and { to = c, items = items, money = money } or nil
end

local f = CreateFrame("Frame")
local bagsDirty, bankDirty, bankOpen = false, false, false
local function on(event, fn) f:RegisterEvent(event); f[event] = fn end
f:SetScript("OnEvent", function(self, event, ...) self[event](...) end)

local function scanBags()
	bagsDirty = false
	me.bags = me.bags or {}
	scan(BAGS, me.bags)
	me.seen = time()
end
local function scanBank()
	bankDirty = false
	me.bank = me.bank or {}
	scan(BANK, me.bank)
	me.bankAt = time()
end
local function bankOpened()
	bankOpen = true
	scanBank()
end
local function money() me.money = GetMoney() end

on("PLAYER_LOGIN", function()
	local first, last = UnitName("player")
	local name = last and last ~= "" and (first .. " " .. last) or first
	local c = chars()[name] or {}
	chars()[name] = c
	c.faction, c.realm, c.class = UnitFactionGroup("player"), GetRealmName(), select(2, UnitClass("player"))
	me = c
	scanBags()
	money()
	-- Blizzard_MailFrame loads before any addon: a post-hook on its own Lua, never on the API.
	hooksecurefunc("SendMailFrame_SendMail", function() A.Sending(SendMailNameEditBox:GetText()) end)
end)
on("BAG_UPDATE", function(bag)
	if IN_BAGS[bag] then bagsDirty = true elseif bankOpen and IN_BANK[bag] then bankDirty = true end
end)
on("BAG_UPDATE_DELAYED", function()
	if not me then return end
	if bagsDirty then scanBags() end
	if bankDirty and bankOpen then scanBank() end
end)
on("BAG_CONTAINER_UPDATE", function() if me then scanBags() end end)
on("PLAYER_MONEY", function() if me then money() end end)
on("BANKFRAME_OPENED", function() if me then bankOpened() end end)
on("BANKFRAME_CLOSED", function() bankOpen = false end)
local banker = Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker
on("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind) if me and kind == banker then bankOpened() end end)
on("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind) if kind == banker then bankOpen = false end end)
on("MAIL_INBOX_UPDATE", function()
	if not me then return end
	me.mailMoney = 0
	readInbox(me)
end)
on("MAIL_SEND_SUCCESS", function()
	local s = sending
	sending = nil
	if not (s and me) then return end
	s.to.transit = s.to.transit or {}
	table.insert(s.to.transit, { from = UnitName("player"), at = time(), items = s.items, money = s.money })
end)
on("MAIL_FAILED", function() sending = nil end)


-- How many of an item all characters hold: the total, and one row per character holding
-- any ({name, bags, bank, mail, total, faction, me}), most first. Mail counts what is on
-- its way too.
function A.Count(itemID)
	local total, rows = 0, {}
	for name, c in pairs(chars()) do
		local b = c.bags and c.bags[itemID] or 0
		local k = c.bank and c.bank[itemID] or 0
		local m = c.mail and c.mail[itemID] or 0
		for _, t in ipairs(c.transit or {}) do m = m + (t.items[itemID] or 0) end
		local n = b + k + m
		if n > 0 then
			total = total + n
			rows[#rows + 1] = { name = name, bags = b, bank = k, mail = m, total = n, faction = c.faction, me = c == me }
		end
	end
	table.sort(rows, function(x, y) return x.total > y.total end)
	return total, rows
end

-- Every character: {name, faction, class, money, seen, bankAt, mailAt, mailExpires, me}.
function A.List()
	local out = {}
	for name, c in pairs(chars()) do
		out[#out + 1] = { name = name, faction = c.faction, class = c.class, money = c.money or 0,
			seen = c.seen, bankAt = c.bankAt, mailAt = c.mailAt, mailExpires = c.mailExpires, me = c == me }
	end
	table.sort(out, function(x, y) return x.money > y.money end)
	return out
end

local function ago(t) return t and ("%.1f h ago"):format((time() - t) / 3600) or "never" end

-- The strip's text: one item's holders, or (nil) every character with gold and when each
-- place was last seen.
function WowCompanion_AltsText(itemID)
	local o = {}
	if itemID then
		local total, rows = A.Count(itemID)
		o[1] = ("item %d: %d in all"):format(itemID, total)
		for _, r in ipairs(rows) do
			o[#o + 1] = ("%s (%s)%s: %d (bags %d, bank %d, mail %d)"):format(r.name, r.faction or "?",
				r.me and " [you]" or "", r.total, r.bags, r.bank, r.mail)
		end
	else
		for _, c in ipairs(A.List()) do
			o[#o + 1] = ("%s (%s %s)%s: %s; bags %s, bank %s, mail %s%s"):format(c.name, c.faction or "?",
				c.class or "?", c.me and " [you]" or "", ("%dg%02ds"):format(math.floor(c.money / 10000),
				math.floor(c.money / 100) % 100), ago(c.seen), ago(c.bankAt),
				ago(c.mailAt), c.mailExpires and ("; mail expires in %.1f days"):format((c.mailExpires - time()) / 86400) or "")
		end
	end
	return table.concat(o, "\n")
end
