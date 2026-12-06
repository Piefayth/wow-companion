-- The Mail tab: the mailbox, as Blizzard's mail window offers it (Blizzard_MailFrame), on Core's tool
-- page (WC.ToolPage). At a mailbox it is the mailbox (Mailbox.lua stands it in for Blizzard's window);
-- away it says so. Its home is the inbox:
--   ERRANDS: the open errands done at a mailbox (place nearest "mailbox") with a button, cross their own
--     press (WC.Errands.PressOf), or why its last press failed;
--   Take all: Blizzard's Open All (WC.Mail.Collect: COD and GM mail left for their own presses);
--   the house's mail first, by kind (SOLD, BOUGHT, CAME BACK), as the Auction tab's Collect counts it,
--     then every other mail, each in the game's order; cross opens it.
-- A mail's place: its money and each attachment a row, cross takes it (a COD's row pays it: the
-- player's press on the secure button, so the take runs inside it; no press while the gold is short);
-- last, Return or Delete (Blizzard's word for that mail), held as Yours' cancel is, the hold standing in
-- for Blizzard's confirmation. Beside the rows, the mail's facts. The page closes as the game closes
-- that mail (taken empty, returned, deleted), or when its place no longer holds it; every press asks
-- the mailbox again (WC.Mail's "Changed"), so none acts on another mail. A press that sent nothing, or
-- that the game failed, says why on its row a moment, never in chat.
-- Sending is not here yet: it waits on the live trials of SetSendMailMoney and SendMail from our press.
if not (WC.Companion and WC.Companion.AddTab and WC.Mail) then return end
local tool
local MAIL_ICON = [[Interface\Icons\INV_Letter_15]]
local HOLD = 0.8 -- seconds cross is held to return or delete a mail, as Yours' cancel
local SAID_FOR = 4 -- seconds a press's answer stays on its row
local function money(c) return WC.AuctionMoney(c or 0) end
local function gold() return money(GetMoney()) end

-- a press's answer on its row, a moment
local said = {}
local function say(key, words)
	said[key] = { words = words, at = GetTime() }
	if tool then tool:Draw() end
	C_Timer.After(SAID_FOR, function() if tool then tool:Later() end end)
end
local function saying(key)
	local s = said[key]
	return s and GetTime() - s.at < SAID_FOR and s.words or nil
end

local function days(d)
	if not d then return nil end
	return d >= 1 and ("%d d"):format(math.floor(d)) or ("%d h"):format(math.max(1, math.floor(d * 24)))
end
local function itemWords(name, n) return (n and n > 1 and "%s x%d" or "%s"):format(name or "?", n or 1) end
local function keyOf(m) return ("mail:%d:%s:%s"):format(m.index, tostring(m.sender), tostring(m.subject)) end

-- A mail --------------------------------------------------------------------------------------------
-- The mail a page is about is followed by its place: the game says which place it closes
-- (MAIL_CLOSED_ITEM, Mail.lua), and a place closed before it moves it up one. Its own closing closes
-- the page; at each draw it must still be the mail read there (sender and subject), else the page
-- closes too (a mail come in at the top moves every place, and the game says nothing of it).
local pages = setmetatable({}, { __mode = "k" }) -- place -> the mail it follows
local function closePage(place)
	-- back to the inbox, a frame on (never inside a draw)
	C_Timer.After(0, function() if tool and tool:Top() == place then tool:Pop() end end)
end
local function current(place)
	local first = pages[place]
	if not (first and first.index) then return nil end
	local now = WC.Mail.Open() and WC.Mail.Inbox()[first.index]
	if now and now.sender == first.sender and now.subject == first.subject then return now end
end
local function mailPlace(first)
	local place = { id = keyOf(first), title = first.house and first.name or first.sender or "Mail", layout = "split",
		icon = function() return first.icon end }
	pages[place] = { index = first.index, sender = first.sender, subject = first.subject }
	-- a press's answer, on its row of this mail's page
	local function key(row) return place.id .. ":" .. row end
	function place.head()
		local m = current(place)
		return gold(), m and days(m.days) or nil
	end
	function place.items()
		local m = current(place)
		if not m then
			closePage(place)
			return {}
		end
		local out = {}
		local function answered(row) return function(why) if why then say(key(row), why) end end end
		if m.money > 0 then
			out[#out + 1] = { key = "money", name = "Money", right = money(m.money), icon = [[Interface\Icons\INV_Misc_Coin_01]],
				detail = saying(key("money")),
				press = { words = "Take", fn = function()
					local ok, why = WC.Mail.Take(m, nil, answered("money"))
					if not ok then say(key("money"), why) end
				end } }
		end
		local short = m.cod > GetMoney()
		for i, it in ipairs(m.items) do
			local row = "item:" .. it.slot
			local r = { key = row, name = itemWords(it.name, it.n), icon = it.icon, tip = "item:" .. it.id,
				detail = saying(key(row)), label = i == 1 and "ATTACHED" or nil }
			if m.cod > 0 then
				r.right = money(m.cod)
				r.dim = short
			end
			if not short then
				-- a COD's take spends: the secure button's press, so the take runs inside the player's
				r.press = { words = m.cod > 0 and ("Pay %s"):format(money(m.cod)) or "Take", secure = m.cod > 0 or nil,
					fn = function()
						local ok, why = WC.Mail.Take(m, it, answered(row))
						if not ok then say(key(row), why) end
					end }
			end
			out[#out + 1] = r
		end
		-- Blizzard's own word for what the mail allows: delete, or return to its sender
		local word = m.canDelete and "Delete" or "Return"
		out[#out + 1] = { key = "end", name = word, detail = saying(key("end")), label = "MAIL",
			icon = [[Interface\Icons\INV_Misc_Note_02]],
			press = { words = word, secure = true, hold = HOLD, fn = function()
				local ok, why = (m.canDelete and WC.Mail.Delete or WC.Mail.Return)(m)
				if ok then tool:Pop() else say(key("end"), why) end
			end } }
		return out
	end
	function place.panel(t)
		local m = current(place)
		if not m then return t:Lines({}) end
		local lines = { { text = "From", value = m.sender or "?" }, { text = "Subject", value = m.subject or "" },
			{ text = "Left", value = days(m.days) } }
		if m.money > 0 then lines[#lines + 1] = { text = "Money", value = money(m.money) } end
		if m.cod > 0 then lines[#lines + 1] = { text = "COD", value = money(m.cod), kind = m.cod > GetMoney() and "bad" or nil } end
		t:Lines(lines)
	end
	return place
end
-- the game closed the mail at index: a page on it closes, a page on one after it moves up
WC.Module("MailTab"):On("MAIL_CLOSED_ITEM", function(index)
	for place, mail in pairs(pages) do
		if mail.index == index then
			mail.index = nil
			closePage(place)
		elseif mail.index and mail.index > index then
			mail.index = mail.index - 1
		end
	end
end)

-- The inbox -------------------------------------------------------------------------------------------
local inbox = { id = "inbox", title = "Mail", layout = "split", icon = function() return MAIL_ICON end }
function inbox.head()
	if not WC.Mail.Open() then return gold() end
	local list, more = WC.Mail.Inbox()
	return gold(), more > 0 and ("%d of %d"):format(#list, #list + more) or nil
end
-- the runs, each mail in the first it fits, the house's first; MAIL every other
local KINDS = { { "SOLD", function(m) return m.invoice == "seller" end }, { "BOUGHT", function(m) return m.invoice == "buyer" end },
	{ "CAME BACK", function(m) return m.returned and not m.invoice end }, { "MAIL", function() return true end } }
local function mailRow(m)
	local first = m.items[1]
	local row = { key = keyOf(m), icon = first and first.icon or m.icon, tip = first and "item:" .. first.id or nil, m = m,
		go = mailPlace(m), dim = m.cod > GetMoney() }
	if m.house then
		row.name = itemWords(m.name or (first and first.name), m.count or (first and first.n))
	else
		row.name, row.detail = m.sender or "?", m.subject
	end
	row.right = m.cod > 0 and ("COD %s"):format(money(m.cod)) or m.money > 0 and money(m.money) or nil
	return row
end
function inbox.items()
	local out = {}
	local E = WC.Errands
	if E and E.List then
		for _, e in ipairs(E.List()) do
			local press = e.place and e.place.nearest == "mailbox" and E.PressOf(e)
			if press then
				out[#out + 1] = { key = "errand:" .. e.id, name = e.text or "A step", press = press, detail = E.FailedWords(e),
					icon = [[Interface\Icons\INV_Misc_Note_01]], label = #out == 0 and "ERRANDS" or nil, e = e }
			end
		end
	end
	if not WC.Mail.Open() then
		inbox.empty = "No mailbox"
		return out
	end
	inbox.empty = "No mail"
	local mails = WC.Mail.Inbox()
	if #mails == 0 then return out end
	-- what Take all would take: Blizzard's Open All leaves a COD's and a GM's mail
	local coins, things = 0, 0
	for _, m in ipairs(mails) do
		if not (m.gm or m.cod > 0) then coins, things = coins + m.money, things + #m.items end
	end
	local taking = WC.Mail.Taking()
	local all = { key = "all", name = "Take all", icon = MAIL_ICON, dim = coins == 0 and things == 0,
		detail = taking and ("Taking   %d"):format(taking.took) or ("%d items"):format(things),
		right = coins > 0 and money(coins) or nil }
	if not all.dim and not taking then all.press = { words = "Take all", fn = function() WC.Mail.Collect() end } end
	out[#out + 1] = all
	local runs = {}
	for _, m in ipairs(mails) do
		for i, k in ipairs(KINDS) do
			if k[2](m) then
				runs[i] = runs[i] or {}
				table.insert(runs[i], m)
				break
			end
		end
	end
	for i, k in ipairs(KINDS) do
		for j, m in ipairs(runs[i] or {}) do
			local row = mailRow(m)
			if j == 1 then row.label = k[1] end
			out[#out + 1] = row
		end
	end
	return out
end
function inbox.panel(t, item)
	local m = item and item.m
	if item and item.e then return t:Lines({ { text = item.e.text or "", kind = "title" } }) end
	if not m then return t:Lines({}) end
	local lines = { { text = "From", value = m.sender or "?" }, { text = "Subject", value = m.subject or "" },
		{ text = "Left", value = days(m.days) } }
	if m.money > 0 then lines[#lines + 1] = { text = "Money", value = money(m.money) } end
	if m.cod > 0 then lines[#lines + 1] = { text = "COD", value = money(m.cod), kind = m.cod > GetMoney() and "bad" or nil } end
	for i, it in ipairs(m.items) do
		if i == 1 then lines[#lines + 1] = { text = "ATTACHED", kind = "head" } end
		lines[#lines + 1] = { text = itemWords(it.name, it.n), icon = it.icon }
	end
	t:Lines(lines)
end

WC.Companion.AddTab("Mail", function(p)
	tool = WC.ToolPage(p, inbox, "Mail", { "MAIL_TAKE", "ERRANDS_CHANGED" },
		{ "MAIL_INBOX_UPDATE", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
			"PLAYER_MONEY", "BAG_UPDATE_DELAYED" })
	tool.lights = function() return { { icon = MAIL_ICON, on = WC.Mail.Open() } } end
	WC.MailTab = { tool = tool }
end)
