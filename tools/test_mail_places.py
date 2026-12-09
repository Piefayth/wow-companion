"""The Counter's mailbox places (addon/WowCompanion_Bags/MailPlaces.lua) on Core's real tool page, the mailbox a stand-in.

    python -I tools/test_mail_places.py      (needs lupa)

Walks the jobs the tab is for:
  - away from a mailbox: the errands done at one, and nothing of the mail;
  - at a mailbox, the inbox: the errands first, Take all (what Blizzard's Open All would take: a COD's
    and a GM's mail left), then the house's mail by kind (SOLD, BOUGHT, CAME BACK), then every other
    mail; each run's label on its first row; Take all presses WC.Mail.Collect;
  - a mail: its money and each attachment a row whose cross takes it; a COD's row pays it, and has no
    press while the gold is short; last Return or Delete (Blizzard's word for the mail), held, on the
    hold button; a press that sent nothing says why on its row;
  - a mail page follows its mail as the game closes mail before it (CLOSE_INBOX_ITEM, on the bus), and
    closes as the game closes its own, or when its place no longer holds it;
  - Send: its attachment slots attached as Blizzard's are, from the cursor (put, swap, take back out),
    by cross on the lit slot or the mouse's click or drop, dim away; the panel's item kept through a
    take and a put; the list-style attaching gone from every file;
  - every text in its room at the window's three sizes.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import harness_counter as counter  # noqa: E402 (its stand-in of the game and the window's widths)

ROOT = counter.ROOT
CORE, BAGS = counter.CORE, counter.BAGS

MAIL = r"""
local module = WC.Module
WC.Module = function(...)
	local m = module(...)
	m.Event = m.On
	return m
end
GetInboxItemLink = function(index, slot) return ("inbox:%d:%d"):format(index,slot) end
GetSendMailItemLink = function(slot)
	for _, it in ipairs(ATTACHED) do if it.slot == slot then return it.link or ("item:" .. it.id) end end
end
TIMERS = {}
C_Timer = { After = function(_, fn) TIMERS[#TIMERS + 1] = fn end }
function RUN_TIMERS() local t = TIMERS TIMERS = {} for _, fn in ipairs(t) do fn() end end
MAILOPEN, CALLS = false, {}
local function call(s) CALLS[#CALLS + 1] = s end
function TAKECALLS() local s = table.concat(CALLS, " | ") CALLS = {} return s end
INBOX = {
	{ sender = "Horde Auction House", subject = "Auction successful: Light Leather", money = 1045, cod = 0, days = 29.5,
		invoice = "seller", name = "Light Leather", count = 10, house = true, items = {}, canDelete = true, icon = 1,
		other = "Buyer Bo", bid = 1100, deposit = 20, cut = 55 },
	{ sender = "Horde Auction House", subject = "Auction won: Heavy Leather", money = 0, cod = 0, days = 29.5,
		invoice = "buyer", name = "Heavy Leather", count = 20, house = true, canDelete = true, icon = 1, other = "Seller Sam", bid = 4000,
		items = { { slot = 1, id = 4234, n = 20, name = "Heavy Leather", icon = 2 } } },
	{ sender = "Horde Auction House", subject = "Auction expired: Stranglekelp", money = 0, cod = 0, days = 29.5,
		returned = true, house = true, canDelete = true, icon = 1,
		items = { { slot = 1, id = 3820, n = 3, name = "Stranglekelp", icon = 3 } } },
	{ sender = "Trader Joe", subject = "Your belt", money = 0, cod = 500, days = 2.5, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9999, n = 1, name = "Bandit Cinch", icon = 4 } } },
	{ sender = "Game Master", subject = "Restored", money = 0, cod = 0, days = 0.5, gm = true, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9998, n = 1, name = "Plate Helm", icon = 5 } } },
	{ sender = "Bank Alt", subject = "gold", money = 300, cod = 0, days = 30, canDelete = false, icon = 1, body = "for the auction house",
		items = { { slot = 2, id = 2318, n = 5, name = "Light Leather", icon = 2 }, { slot = 7, id = 9997, n = 1, name = "Silk Gloves", icon = 6 } } },
}
FREE, MORE = 10, 0
C_Container = C_Container or {}
C_Container.CalculateTotalNumberOfFreeBagSlots = function() return FREE end
INBOX_ALL = {}
for i, m in ipairs(INBOX) do INBOX_ALL[i] = m end
ANSWER = nil -- what WC.Mail's presses answer: nil, true; else false and this
MAIL_REVISION = 0
WC.Mail = {
	Revision = function() return MAIL_REVISION end,
	Open = function() return MAILOPEN end,
	Inbox = function()
		local out = {}
		for i, m in ipairs(INBOX) do m.index = i out[i] = m end
		return out, MORE, MORE > 0 and #out < 100
	end,
	Taking = function() return TAKING end,
	-- the presses' questions, as Mail.lua's: a refusal planted (CANT.collect, take, act, send, slot:
	-- any word), else what this stand-in's own state refuses
	CanCollect = function() if CANT.collect then return false, CANT.collect end if not MAILOPEN then return false, "Not here" end return true end,
	CanTake = function(m, it)
		if CANT.take then return false, CANT.take end
		if not MAILOPEN then return false, "Not here" end
		if it and m.cod > GOLD then return false, "Gold" end
		return true
	end,
	CanAct = function() if CANT.act then return false, CANT.act end if not MAILOPEN then return false, "Not here" end return true end,
	CanSend = function()
		if CANT.send then return false, CANT.send end
		if not MAILOPEN then return false, "Not here" end
		if WC.Mail.draft.to == "" then return false, "No name" end
		if WC.Mail.Postage() + (WC.Mail.draft.cod and 0 or WC.Mail.draft.money) > GOLD then return false, "Gold" end
		return true
	end,
	CanClick = function()
		if CANT.slot then return false, CANT.slot end
		if not MAILOPEN then return false, "Not here" end
		return true
	end,
	CollectLetter = function(m) call("letter " .. m.index) end,
	Collect = function(pick) call(pick and "collect some" or "collect all") end,
	Take = function(m, it, onDone) call(("take %s %s"):format(m.subject, it and it.id or "money")) if ANSWER then return false, ANSWER end return true end,
	Return = function(m) call("return " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	Delete = function(m) call("delete " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	draft = { to = "", subject = "", body = "", money = 0, cod = false },
	Attached = function() return ATTACHED end,
	-- Blizzard's click on attachment slot i (what it does with the cursor is the game's)
	Click = function(i)
		local ok, why = WC.Mail.CanClick()
		if not ok then return false, why end
		call("click " .. i)
		return true
	end,
	Postage = function() return POSTAGE end,
	Composing = function(on) COMPOSING = on end,
	Characters = function() return { "Bank Alt", "Crafter Two" } end,
	Send = function() call("send " .. WC.Mail.draft.to .. " " .. WC.Mail.draft.money .. (WC.Mail.draft.cod and " cod" or "")) return true end,
	Sending = function() return nil end,
	Letters = function() if MAILOPEN then if CANT.collect ~= "Loading mail" then return INBOX, MORE end return end return { { sender = "Bank Alt", subject = "Supplies" } }, 0, 0 end,
	Text = function(m) m.opened = true return m.body end,
}
ATTACHED = {}
CANT = {}
POSTAGE = 30
ON_CURSOR = false -- an item on the cursor
CursorHasItem = function() return ON_CURSOR end
GetCursorInfo = function() if ON_CURSOR then return "item", 2318, "item:2318" end end
WC.Market = WC.Market or {}
WC.Market.Open = WC.Market.Open or function() return nil end
ATTACHMENTS_MAX_SEND = 12
C_Mail = { IsCODEnabled = function() return true end }
GetMoney = function() return GOLD end
-- the item table: one id for Light Leather's exact name
WowCompanionItems = { Named = function(name) return name == "Light Leather" and { 2318 } or name == "Twin" and { 1, 2 } or {} end }
NOW = 0
GetTime = function() return NOW end
GetCVarBool = function() return false end
"""

WALK = r"""
-- the Counter's tool, as AuctionCounter.lua makes it, here with the Inbox as its home
local tool = WC.ToolPage(PAGE, WC.MailPlaces.inbox, "Counter", { "MAIL_TAKE", "MAIL_SEND", "ERRANDS_CHANGED" }, {})
WC.AuctionBuying.tool = tool
local pad = PAGE.pad
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local function cross(seconds)
	if pad.crossButton() ~= "WCToolHoldCounter" then return pad.cross() end
	local hb = _G.WCToolHoldCounter
	hb.scripts.PreClick(hb, "LeftButton", true)
	NOW = NOW + (seconds or 0)
	hb.scripts.PreClick(hb, "LeftButton", false)
	WCToolRelease("Counter")
end
local out = {}
out.draw_rule = ""
do
	local draw = tool.Draw
	tool.Draw = function(self, ...)
		draw(self, ...)
		if not self.page.scroll:IsShown() then out.draw_rule = out.draw_rule .. self:Top().id .. ":scroll-hidden " end
		for _, row in pairs(self.list.painted) do
			local it = row.entry
			if it and row.shown ~= false then
				local press, cant = self.PressOf(it), self.CantOf(it)
				-- (a state row, an errand, is never dim: only its verb greys, the player, 2026-12-09)
				if (row.dim and press) or (cant and it.kind ~= "thing" and not row.dim) or (it.kind == "thing" and (row.dim or row.inert))
					or (row.dim and (self.chosen == it.key or row.chosen or row.lamp:IsShown() or not row.inert)) then
					out.draw_rule = out.draw_rule .. self:Top().id .. ":" .. tostring(it.key) .. " "
				end
			end
		end
	end
end
local function rows()
	local t = {}
	for _, it in ipairs(tool.formFocus and tool.fields or tool.items) do t[#t + 1] = it.key .. (it.label and ("[" .. it.label .. "]") or "") end
	return table.concat(t, ",")
end
local function prompt(key)
	for _, p in ipairs(pad.prompts()) do if p[1] == key then return p[2] end end
end
local function choose(key)
	if tool.formFocus then tool.formKey=key else tool.chosen=key end
	tool:Draw()
end
local function openLetter()
	local menu=pad.menu()
	assert(menu[1][1]=="Open")
	menu[1][2]()
	assert(tool.formFocus and tool:Top()==WC.MailPlaces.inbox)
end
local function item(key) for _, it in ipairs(tool.formFocus and tool.fields or tool.items) do if it.key == key then return it end end end
local fits = {}
local function fit()
	for _, w in ipairs(PAGE_WIDTHS) do
		for _, b in ipairs(FIT(tool, w)) do fits[#fits + 1] = b end
	end
end

-- away: the errand at a mailbox a live stop, its verb greyed "Not here"; the waiting rows usable stops
tool:Draw()
out.away = rows()
out.away_errand_press = tool.PressOf(item("errand:7")) ~= nil
out.away_errand_state = ("%s|%s|%s"):format(tostring(tool.list:RowOf("errand:7").dim), tostring(tool.list:RowOf("errand:7").stateWords:GetText()),
	tostring(tool.CantOf(item("errand:7"))))
out.away_chosen = tool.chosen
out.away_empty = tool:Top().empty
fit()

-- at a mailbox
MAILOPEN = true
tool:Draw()
do
	local saved, mouse = INBOX, WC.Mouse
	local blocked = {sender="Alt",subject="stack",money=0,cod=0,attached=1,items={{id=9,n=1,slot=1,name="Item"}}}
	local coins = {sender="Alt",subject="coins",money=100,cod=0,items={}}
	for _, mode in ipairs({false,true}) do for _, width in ipairs(PAGE_WIDTHS) do
		WC.Mouse=function() return mode end
		local y,h
		local function state(mails,free,refusal,taking,why,detail,right)
			INBOX,FREE,CANT.collect,TAKING=mails,free,refusal,taking
			assert(#FIT(tool,width)==0, "Take all layout at "..width)
			local it = item("all")
			assert(it and it.cant==why and it.detail==detail and it.right==right, "wrong Take all presentation: "..tostring(it and it.detail))
			local pos=tool.list.tops[2]
			assert(tool.items[2]==it and pos and (not y or y==pos.y and h==pos.h),"Take all moved")
			y,h=pos.y,pos.h
			-- one status on the page: the row's words say what is still loading, never the band or the
			-- panel too (the band and the row both said "Loading mail", the panel and the row "Loading
			-- attachments", 2026-12-09)
			local lines, real = {}, tool.Lines
			tool.Lines = function(self, l) lines = l return real(self, l) end
			tool.chosen = "all"
			tool:Draw()
			tool.Lines = real
			local said = 0
			for _, w in ipairs({ tool.age:GetText() or "", tool.state:GetText() or "", it.detail or "" }) do
				if w:find("Loading") then said = said + 1 end
			end
			for _, l in ipairs(lines or {}) do if (l.text or ""):find("Loading") then said = said + 1 end end
			assert(said <= 1, ("%d statuses say it is loading (band %q, row %q)"):format(said, tostring(tool.age:GetText()), tostring(it.detail)))
			if why or taking then
				assert(not tool.PressOf(it))
				tool:Press(it)
				for _, v in ipairs(tool:RowVerbs(it)) do assert(v.disabled, "a disabled Take all offers "..v.label) end
				assert(TAKECALLS()=="","disabled Take all acted")
			end
		end
		state({},0,"Loading mail",nil,"Loading mail","Loading mail")
		assert(WC.MailPlaces.inbox.summary()=="Loading mail")
		state({},0,nil,nil,"Empty","No mail")
		assert(WC.MailPlaces.inbox.summary()=="No mail")
		state({blocked},0,nil,nil,"Bags full","Bags full: items stay")
		state({blocked,coins},0,nil,nil,nil,"Bags full: items stay","100c")
		state({blocked},0,"Busy",{took=1},"Busy","Taking   1")
		state({blocked},0,nil,nil,"Bags full","Bags full: items stay")
		blocked.items={}
		state({blocked},1,nil,nil,"Loading attachments","Loading attachments")
		blocked.items={{id=9,n=1,slot=1,name="Item"}}
		state({blocked},1,nil,nil,nil,"1 item")
	end end
	INBOX,FREE,WC.Mouse=saved,10,mouse
	tool:Draw()
end
do
	local was=WC.Mouse; WC.Mouse=function() return true end
	local chosen=tool.chosen
	local b=assert(tool.list:RowOf("mail:6:Bank Alt:gold")); HOVER=b; if b.scripts.OnEnter then b.scripts.OnEnter(b) end; tool:Draw()
	-- hover takes the faint light alone (Style.RowHover), never the lamp or the selection (2026-12-08)
	assert(not b.chosen and b.hoverLight:IsShown() and tool.chosen==chosen)
	HOVER=nil; b.scripts.OnLeave(b); assert(not b.chosen)
	WC.Mouse=was; tool:Draw()
end
out.inbox = rows()
local all = item("all")
out.all_right, out.all_detail = all.right, all.detail
do
	local lay, show = tool.Lines, tool.ShowChart
	tool.Lines = function(self, l) LAST_LINES = l return lay(self, l) end
	-- the panel asks for its chart (it may give way to the lines where the panel is short)
	tool.ShowChart = function(self, on) CHART_ASKED = on return show(self, on) end
end
choose("all")
do
	local t = {}
	for _, l in ipairs(LAST_LINES or {}) do
		t[#t + 1] = (l.text or "") .. (l.cells and ("[" .. tostring(l.cells[1]) .. " " .. tostring(l.cells[2]) .. "]") or "") .. (l.value and ("=" .. l.value) or "")
	end
	out.all_preview = table.concat(t, "|")
end
-- a mail's side, as each kind shows it
local function said()
	local t = {}
	for _, l in ipairs(LAST_LINES or {}) do
		t[#t + 1] = (l.text or "") .. (l.cells and ("[" .. tostring(l.cells[1]) .. " " .. tostring(l.cells[2]) .. "]") or "") .. (l.value and ("=" .. l.value) or "")
	end
	return table.concat(t, "|")
end
do
	choose("mail:2:Horde Auction House:Auction won: Heavy Leather")
	out.side_bought, out.side_bought_chart = said(), CHART_ASKED
	choose("mail:1:Horde Auction House:Auction successful: Light Leather")
	out.side_sold = said()
	INBOX[1].invoice = "seller_temp_invoice" INBOX[1].etaHour, INBOX[1].etaMin = 14, 5
	tool:Draw()
	out.side_pending = said()
	INBOX[1].invoice, INBOX[1].name = "seller", "Twin"
	tool:Draw()
	out.side_twin = said()
	INBOX[1].name, INBOX[1].etaHour = "Light Leather", nil
	choose("mail:3:Horde Auction House:Auction expired: Stranglekelp")
	out.side_back = said()
	-- an outbid's refund: its subject, what came back
	table.insert(INBOX, { sender = "Horde Auction House", subject = "Outbid on Tangy", money = 250, cod = 0, days = 29.5,
		house = true, houseKind = "outbid", canDelete = true, icon = 1, items = {} })
	tool:Draw()
	choose("mail:7:Horde Auction House:Outbid on Tangy")
	out.side_outbid = said()
	table.remove(INBOX, 7)
	tool:Draw()
	INBOX[3].houseKind = "canceled"
	choose("mail:3:Horde Auction House:Auction expired: Stranglekelp")
	out.side_canceled = said()
	INBOX[3].houseKind = nil
	choose("mail:6:Bank Alt:gold")
	out.side_letter = said()
	-- one name: a mail of one item is that item's row (the panel's block names it, its lines never
	-- again); a mail of several is no one item's
	local tips = {}
	for _, it in ipairs(tool.items) do
		if it.key == "mail:3:Horde Auction House:Auction expired: Stranglekelp" or it.key == "mail:6:Bank Alt:gold" or it.key == "mail:4:Trader Joe:Your belt" then tips[#tips + 1] = tostring(it.tip) end
	end
	out.mail_tips = table.concat(tips, ",")
	out.letter_wraps = LAST_LINES[#LAST_LINES].wrap == true and LAST_LINES[3].wrap == true
	choose("all")
end
out.all_words = prompt("PAD1")
cross()
out.all_call = TAKECALLS()
fit()
-- the errand's own button
choose("errand:7")
out.errand_button = pad.crossButton()
-- the COD mail's row in Inbox: still opens to read and Return (not dim, a stop!) even with gold short
GOLD = 100
tool:Draw()
out.cod_dim = tool.list:RowOf("mail:4:Trader Joe:Your belt").dim
GOLD = 100000

-- the preview: the whole mail, its letter last
choose("mail:6:Bank Alt:gold")
out.preview_opened = INBOX[6].opened == true
assert(not pad.squareLabel())
cross()
out.letter_call = TAKECALLS()
-- a mail with money and two attachments
choose("mail:6:Bank Alt:gold")
openLetter()
out.mail_title = tool.formTitle
out.mail_rows = rows()
fit()
choose("money")
out.money_words = prompt("PAD1")
cross()
out.money_call = TAKECALLS()
choose("item:7")
cross()
out.item_call = TAKECALLS()
-- a press that sent nothing says why on its row
ANSWER = "Changed"
cross()
TAKECALLS()
out.item_said = item("item:7").detail
ANSWER = nil
choose("end")
out.end_words, out.end_button = prompt("PAD1"), pad.crossButton()
out.end_hold = item("end").press.hold
item("end").press.fn(item("end"))
out.end_call = TAKECALLS()
out.after_return = tool:Top().id
pad.circle()

-- the COD mail: Pay, on the secure button; no press while the gold is short; Delete where the mail allows it
choose("mail:4:Trader Joe:Your belt")
openLetter()
choose("item:1")
out.cod_words, out.cod_button = prompt("PAD1"), pad.crossButton()
GOLD = 100
tool:Draw()
out.cod_short = tool.PressOf(item("item:1")) == nil and tool.formList:RowOf("item:1").dim
GOLD = 100000
tool:Pop()
choose("mail:1:Horde Auction House:Auction successful: Light Leather")
openLetter()
choose("end")
out.sold_end = prompt("PAD1")

-- the game closes a mail before the page's: the page follows its mail up one place; its own: closed
tool:Pop()
choose("mail:6:Bank Alt:gold")
openLetter()
table.remove(INBOX, 2)
for _, fn in ipairs(BUS.MAIL_CLOSED_ITEM or {}) do fn(2) end
tool:Draw()
RUN_TIMERS()
out.followed = tool.formTitle .. " " .. rows()
for _, fn in ipairs(BUS.MAIL_CLOSED_ITEM or {}) do fn(5) end
RUN_TIMERS()
assert(not tool.formFocus)
out.closed_by_game = tool:Top().id
INBOX = INBOX_ALL
-- the mail leaves its place with no word from the game (a mail come in at the top): its page closes
tool:Draw()
choose("mail:1:Horde Auction House:Auction successful: Light Leather")
openLetter()
out.before_leaving = tool.formTitle
table.insert(INBOX, 1, { sender = "New", subject = "hi", money = 0, cod = 0, days = 30, canDelete = false, icon = 1, items = {} })
tool:Draw()
RUN_TIMERS()
out.left_place = tool:Top().id
-- Send: the Counter's door pushes it
tool:Home()
tool:Push(WC.MailPlaces.send)
out.send_rows = rows()
out.body_area = item("body").area == true and item("subject").area == nil
do
	local list, keys = tool.list, {}
	for i, it in ipairs(tool.items) do keys[it.key] = i end
	local function tall(k) local t = list.tops[keys[k]] return t and t.h or 0 end
	out.body_taller = tall("body") > tall("subject")
end
out.composing = COMPOSING
fit()
-- To: left and right through this account's characters
choose("to")
pad.move(1, 0)
pad.move(1, 0)
out.to = WC.Mail.draft.to
-- the slots: the d-pad walks them; cross is Blizzard's click on the lit one, as the cursor stands
choose("slots")
out.slot_first = item("slots").slots.active
pad.move(1, 0)
out.slot_moved = item("slots").slots.active
pad.move(-1, 0)
-- Blizzard's cursor, where the game draws a held item, stands on the lit slot: the page's stop
-- (scroll) is anchored to our spot, laid on the lit slot while it is in view, else on the view
do
	local scroll, cells = tool.page.scroll, tool.list:RowOf("slots").slots.cells
	scroll.GetRect = function() return 0, 0, 500, 400 end
	cells[1].GetRect = function() return 20, 200, 36, 36 end
	cells[2].GetRect = function() return 61, 200, 36, 36 end
	local function spot()
		local p = tool.spot.points[1]
		return p and ("%s %s %s %s,%s %sx%s"):format(p[1], p[2] == scroll and "scroll" or "?", p[3], tostring(p[4]), tostring(p[5]), tool.spot.w, tool.spot.h)
	end
	pad.move(1, 0)
	out.spot_on_slot = spot()
	cells[2].GetRect = function() return 61, 900, 36, 36 end
	tool:Draw()
	out.spot_out_of_view = tostring(tool.spot.points[1] and tool.spot.points[1][2] == scroll and #tool.spot.points)
	out.cursor_anchor = CURSOR_ANCHOR and CURSOR_ANCHOR[1] == scroll and CURSOR_ANCHOR[3] == tool.spot and CURSOR_ANCHOR[2]
	pad.move(-1, 0)
	scroll.GetRect, cells[1].GetRect, cells[2].GetRect = nil, nil, nil
end
-- nothing held on an empty slot: nothing to press, and still a stop (the other slots act)
out.slot_idle = tostring((prompt("PAD1"))) .. " " .. tostring(tool.list:RowOf("slots").dim) .. " " .. tostring(tool.chosen)
TAKECALLS()
-- an item held (picked up from any bags): cross puts it in the lit slot
ON_CURSOR = true
tool:Draw()
out.slot_words = prompt("PAD1")
cross()
out.attach_call, out.after_attach = TAKECALLS(), tool:Top().id
-- in it: the slot shows its count, the panel its item; held again, cross swaps
ATTACHED = { { slot = 1, id = 2318, name = "Light Leather", n = 20, icon = 2 } }
tool:Draw()
out.slot_filled = item("slots").slots.items[1] and item("slots").slots.items[1].count
out.block_filled = tool.itemTip
out.swap_words = prompt("PAD1")
cross()
out.swap_call = TAKECALLS()
-- nothing held: cross takes it onto the cursor
ON_CURSOR = false
tool:Draw()
out.slot_filled_words = prompt("PAD1")
cross()
out.take_call = TAKECALLS()
-- the panel's item through a take and a put: kept while the slot reads empty, another's once it
-- shows another, none on another slot that holds none
ATTACHED = {}
tool:Draw()
out.block_taken = tool.itemTip
ATTACHED = { { slot = 1, id = 4234, name = "Heavy Leather", n = 5, icon = 2 } }
tool:Draw()
out.block_put = tool.itemTip
pad.move(1, 0)
out.block_other = tostring(tool.itemTip)
pad.move(-1, 0)
-- with the mouse: a click on a slot, and an item dragged onto one, are its press
do
	local was,held=WC.Mouse,ON_CURSOR; WC.Mouse=function() return true end
	tool:Draw() -- mouse compose adds its recipient chooser before the attachment grid
	local grid = tool.list:RowOf("slots").slots
	local cell = grid.cells[3]
	local wrapper=tool.list:RowOf("slots")
	HOVER=grid.cells[1]; HOVER.scripts.OnEnter(HOVER); tool:Draw()
	assert(grid.cells[1].lit:IsShown() and not wrapper.chosen and not wrapper.hoverLight:IsShown())
	HOVER=cell; grid.cells[1].scripts.OnLeave(grid.cells[1]); ON_CURSOR=false; cell.scripts.OnEnter(cell)
	assert(not cell.lit:IsShown() and not grid.cells[1].lit:IsShown(),"empty slot has no action")
	ON_CURSOR=true; tool:Draw(); assert(cell.lit:IsShown() and not wrapper.chosen,"drop target only")
	CANT.slot="Not here"; tool:Draw(); assert(not cell.lit:IsShown(),"disabled drop target")
	CANT.slot=nil; HOVER=cell; ON_CURSOR=true; tool:Draw()
	cell.scripts.OnMouseDown(cell, "LeftButton")
	cell.scripts.OnClick(cell, "LeftButton")
	out.mouse_click = TAKECALLS() .. " " .. item("slots").slots.active
	cell.scripts.OnEnter(cell)
	cell.scripts.OnReceiveDrag(cell)
	out.mouse_drop = TAKECALLS()
	-- the slots dim (no mailbox): neither takes
	CANT.slot = "Not here"
	tool:Draw()
	cell.scripts.OnClick(cell, "LeftButton")
	cell.scripts.OnReceiveDrag(cell)
	out.mouse_dim = TAKECALLS()
	CANT.slot=nil; tool:Draw()
	cell.scripts.OnMouseDown(cell,"LeftButton")
	ATTACHED[#ATTACHED+1] = { slot = 3, id = 123, n = 1, name = "Test" }
	tool:Draw(); cell.scripts.OnClick(cell,"LeftButton")
	assert(TAKECALLS()=="","click replaced a changed attachment")
	cell.scripts.OnEnter(cell)
	table.remove(ATTACHED); tool:Draw(); cell.scripts.OnReceiveDrag(cell)
	assert(TAKECALLS()=="","drop replaced a changed attachment")
	HOVER=nil; ON_CURSOR=held; WC.Mouse=was
	CANT.slot = nil
	tool:Draw()
end
-- the postage and the COD as the attachments change
POSTAGE = 60
choose("how")
pad.move(1, 0)
out.cod_on = WC.Mail.draft.cod
WC.Mail.draft.money = 5
tool:Draw()
out.panel_attached = said()
ATTACHED, POSTAGE = {}, 30
tool:Draw()
out.panel_none = said() .. " " .. item("how").name
WC.Mail.draft.money, WC.Mail.draft.cod = 0, false
ATTACHED = { { slot = 1, id = 2318, name = "Light Leather", n = 20, icon = 2 } }
choose("slots")
pad.move(-1, 0)
pad.move(-1, 0)
-- down from the first line of slots goes to the second, from the last line to the next row
local row = tool.list:RowOf("slots")
out.a_line = row and row.slots and row.slots.aLine
pad.move(0, 1)
out.slot_down = item("slots") and tool:Chosen().key .. ":" .. item("slots").slots.active
pad.move(0, 1)
out.left_slots = tool:Chosen().key
choose("how")
pad.move(1, 0)
out.cod = WC.Mail.draft.cod
-- the amount, coin by coin: Set, then up adds one of the coin
choose("amount")
cross()
pad.move(0, -1)
out.amount = WC.Mail.draft.money
tool:Edit(nil)
fit()
-- Send: on the secure button, its sum the postage (a COD's money is the receiver's to pay)
choose("send")
out.send_words, out.send_button, out.send_right = prompt("PAD1"), pad.crossButton(), item("send").right
item("send").press.fn(item("send"))
out.send_call = TAKECALLS()
-- leaving the page stops composing
tool:Pop()
out.composing_after = COMPOSING

-- The one rule ("dim means can't act now", dim rows not cursor stops, whole-row disabled look):
-- for each press of the mailbox's pages, a refusal planted: its row is dim, inert, has no press,
-- a thing still a stop the cursor reads (the player, 2026-12-08), ignores mouse clicks and shows no hover
-- light; unplanted, the press is back
do
	local faults = {}
	local function checkWalk(tag)
		local entries = tool.formFocus and tool.fields or tool.items
		local n = #entries
		local want, visited = {}, {}
		for _, it in ipairs(tool.formFocus and tool.fields or tool.items) do
			if not tool.IsDim(it) then want[#want + 1] = it.key end
		end
		tool:Move(-math.max(1, n))
		local function record()
			if tool:InputRow() then
				local it = tool:InputRow()
				local row = tool.list:RowOf(tool.chosen)
				if tool.IsDim(it) then
					faults[#faults + 1] = tag .. ": cursor landed on dim row " .. tostring(tool.chosen)
				end
				visited[it.key] = true
			end
		end
		record()
		for _ = 1, n + 2 do pad.move(0, 1) record() end
		for _ = 1, n + 2 do pad.move(0, -1) record() end
		if #want == 0 then
			if tool:InputRow() then faults[#faults + 1] = tag .. ": chose " .. tostring(tool.chosen) .. " with no usable row" end
			if not (pad.first() == tool.page.scroll and tool.page.scroll:IsShown()) then
				faults[#faults + 1] = tag .. ": no valid shown stop for Blizzard cursor"
			end
		else
			for _, k in ipairs(want) do
				if not visited[k] then faults[#faults + 1] = tag .. ": walk missed usable row " .. k end
			end
		end
	end
	local function holds(name, key, what, word)
		CANT[what] = word
		choose(key)
		local it, row = item(key), tool:FieldRow(key)
		if not it then
			local keys = {}
			for _, x in ipairs(tool.formFocus and tool.fields or tool.items) do keys[#keys + 1] = x.key end
			faults[#faults + 1] = name .. ": no row " .. key .. " on " .. tool:Top().id .. " (" .. table.concat(keys, ",") .. ")"
			CANT[what] = nil
			return
		end
		if not (row and row.dim) then faults[#faults + 1] = name .. ": its row is not dim" end
		if tool.PressOf(it) then faults[#faults + 1] = name .. ": its row still has a press" end
		if tool.CantOf(it) ~= word then faults[#faults + 1] = ("%s: cant is %s, wanted %s"):format(name, tostring(tool.CantOf(it)), word) end
		if (tool.formFocus and tool.formKey or tool.chosen) == key or (row and (row.chosen or row.lamp:IsShown())) then
			faults[#faults + 1] = name .. ": cursor stayed on dim row"
		end
		if row and not row.inert then faults[#faults + 1] = name .. ": dim row not inert" end
		local form = tool.formFocus
		local wasMouse = WC.Mouse
		WC.Mouse = function() return true end
		for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(true) end
		if row and row.hoverLight and row.hoverLight:IsShown() then faults[#faults + 1] = name .. ": dim row has hover light" end
		TAKECALLS()
		local before = tool.chosen
		if row and row.scripts.OnClick then row.scripts.OnClick(row, "LeftButton") end
		if tool.chosen ~= before or TAKECALLS() ~= "" then faults[#faults + 1] = name .. ": mouse click on dim row acted" end
		WC.Mouse = wasMouse
		for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(false) end
		if form then tool:EnterForm() end
		checkWalk(name)
		CANT[what] = nil
		choose(key)
		if not tool.PressOf(item(key)) or tool:FieldRow(key).dim or (tool.formFocus and tool.formKey or tool.chosen) ~= key then
			faults[#faults + 1] = name .. ": unplanted, not usable again"
		end
	end
	MAILOPEN, GOLD, TAKING = true, 100000, nil
	INBOX = {}
	for i, m in ipairs(INBOX_ALL) do INBOX[i] = m end
	tool:Home()
	checkWalk("inbox live")
	holds("Take all", "all", "collect", "Busy")
	choose("mail:7:Bank Alt:gold")
	openLetter()
	holds("a mail's money", "money", "take", "Busy")
	holds("a mail's item", "item:7", "take", "Bags full")
	holds("Return", "end", "act", "Busy")
	tool:Home()
	-- a COD past the gold: Inbox mail row still opens; inside, COD attachment is dim & skipped, Return is usable
	choose("mail:5:Trader Joe:Your belt")
	openLetter()
	GOLD = 100
	choose("item:1")
	if not (item("item:1") and tool.formList:RowOf("item:1")) then faults[#faults + 1] = "a COD past the gold: no row on " .. tool:Top().id
	elseif not tool.formList:RowOf("item:1").dim or tool.PressOf(item("item:1")) or tool.formKey ~= "end" then
		faults[#faults + 1] = "a COD past the gold: attachment lit/pressing or cursor did not move to Return"
	end
	checkWalk("cod mail short of gold")
	GOLD = 100000
	tool:Home()
	-- away from mailbox: the errand and the waiting rows visited
	MAILOPEN = false
	tool:Draw()
	checkWalk("inbox away")
	MAILOPEN = true
	tool:Draw()
	-- Send: with empty draft & no attachments, how (Money/COD) and send are dim & skipped
	ATTACHED = {}
	WC.Mail.draft = { to = "", subject = "", body = "", money = 0, cod = false }
	tool:Push(WC.MailPlaces.send)
	if not (tool.list:RowOf("how").dim and tool.list:RowOf("send").dim) then
		faults[#faults + 1] = "send empty: how and send should be dim"
	end
	checkWalk("send empty draft")
	-- after typing recipient, Send becomes usable (and with attachment, how becomes usable)
	ATTACHED = { { slot = 1, id = 2318, name = "Light Leather", n = 20, icon = 2 } }
	WC.Mail.draft.to = "Bank Alt"
	tool:Draw()
	if tool.list:RowOf("how").dim or tool.list:RowOf("send").dim then
		faults[#faults + 1] = "send ready: how and send should be usable"
	end
	holds("Send", "send", "send", "Busy")
	-- the slots away from the mailbox (the question's own word), and while a send is out
	ON_CURSOR = true
	holds("the slots away", "slots", "slot", "Not here")
	holds("the slots while sending", "slots", "slot", "Busy")
	ON_CURSOR = false
	ATTACHED = {}
	WC.Mail.draft.to = ""
	tool:Home()
	out.rule_faults = table.concat(faults, "; ")
end
out.fits = table.concat(fits, "\n")
-- Real mouse row clicks, pane buttons and hardware edge guards. No transaction on inspection.
do
	local was = WC.Mouse
	WC.Mouse = function() return true end
	MAILOPEN, GOLD, CANT = true, 100000, {}
	INBOX = {
		{ sender = "Trader Joe", subject = "Your belt", items = {{ slot = 1, id = 9999, n = 1, name = "Belt" }}, cod = 500, money = 0 },
		{ sender = "Bank Alt", subject = "gold", items = {}, cod = 0, money = 300 },
		{ sender = "Friend One", subject = "Hello", body = "Just saying hello.", items = {}, cod = 0, money = 0 } }
	tool:Home(); tool:Draw(); TAKECALLS()
	local function clickRow(key)
		local r = assert(tool.list:RowOf(key), key)
		r.scripts.OnMouseDown(r, "LeftButton")
		r.scripts.OnClick(r, "LeftButton")
	end
	local function button(label)
		for _, b in ipairs(REGIONS) do if b.kind == "Button" and b:IsVisible() and type(b.action) == "table" and b.action.label == label then return b end end
		error("No mouse command: " .. label)
	end
	-- a press on a verb's button: its own handlers, as the game calls them
	local fire = MOUSE_EVENT
	local errands = WC.Errands.List
	WC.Errands.List = function() return {} end
	tool:Draw()
	local recycled = assert(tool.list:RowOf("mail:1:Trader Joe:Your belt"))
	recycled.scripts.OnMouseDown(recycled,"LeftButton")
	WC.Errands.List = errands; tool:Draw()
	assert(recycled == tool.list:RowOf("all"), "fixture did not recycle the letter into Take all")
	recycled.scripts.OnClick(recycled,"LeftButton")
	assert(TAKECALLS()=="","envelope release collected the mailbox")
	recycled.scripts.OnMouseDown(recycled,"LeftButton")
	MAIL_REVISION=MAIL_REVISION+1
	for _,fn in ipairs(BUS.MAIL_INBOX_UPDATE or {}) do fn("MAIL_INBOX_UPDATE") end
	tool:Draw(); recycled.scripts.OnClick(recycled,"LeftButton")
	assert(TAKECALLS()=="","Take all accepted old mailbox terms")
	clickRow("mail:3:Friend One:Hello")
	assert(INBOX[3].opened and tool:Top() == WC.MailPlaces.inbox and TAKECALLS() == "", "reading a plain letter changed pages or acted")
	clickRow("mail:1:Trader Joe:Your belt")
	local pay = button("Pay 500c")
	fire(pay,"OnMouseDown"); INBOX[1].cod = 800; fire(pay,"OnClick")
	assert(TAKECALLS() == "", "stale COD paid")
	INBOX[1].cod = 500; clickRow("mail:1:Trader Joe:Your belt")
	pay = button("Pay 500c"); fire(pay,"OnMouseDown"); fire(pay,"OnLeave"); fire(pay,"OnClick")
	assert(TAKECALLS() == "", "drag-off paid")
	fire(pay,"OnMouseDown"); fire(pay,"OnClick"); assert(TAKECALLS()=="take Your belt 9999","fresh COD did not take exactly its attachment")
	local remove = button("Return")
	fire(remove,"OnMouseDown")
	for _, fn in ipairs(BUS.MAIL_CLOSED_ITEM or {}) do fn(1) end
	fire(remove,"OnClick"); assert(TAKECALLS()=="","closed envelope retargeted")
	tool:Push(WC.MailPlaces.send)
	WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.body = "Friend One", "Hello", "Test"
	ATTACHED = {{slot=1,id=9999,n=1,name="Cinch",link="item:9999:variantA"}}
	tool:Draw()
	local send = assert(tool.list:RowOf("send"))
	fire(send,"OnMouseDown"); WC.Mail.draft.to = "Friend Two"; fire(send,"OnClick")
	assert(TAKECALLS()=="","recipient changed under mouse")
	tool:Draw(); send = assert(tool.list:RowOf("send")); fire(send,"OnMouseDown")
	ATTACHED[1].link="item:9999:variantB"; fire(send,"OnClick")
	assert(TAKECALLS()=="","attachment variant changed under mouse")
	tool:Draw(); send = assert(tool.list:RowOf("send")); fire(send,"OnMouseDown"); fire(send,"OnClick")
	assert(TAKECALLS()=="send Friend Two "..WC.Mail.draft.money..(WC.Mail.draft.cod and " cod" or ""),"fresh mail was not sent")
	-- Late text/chart, even while pressed, cannot move the button or swap it for
	-- a different pooled one: the verbs stand in their own dock at the panel's foot. Check the anchors:
	-- the fixture doesn't resolve them.
	local hits=0
	local cmd={words="Test order",expect="terms",fn=function() hits=hits+1 end}
	local place=tool:Top()
	local panelWas,itemsWas=place.panel,place.items
	local entries,key,chart,extras={{text="Loading"}},"same",nil,{}
	place.panel=function(t) t:ShowChart(chart); t:Lines(entries) end
	place.items=function() return {{key=key,kind="thing",name="Order",press=cmd,menu=extras}} end
	tool.chosen=key; tool:Draw()
	local held=button(cmd.words)
	local dock=held:GetParent():GetParent()
	assert(dock.points[1][1]=="BOTTOMLEFT" and dock.points[2][1]=="BOTTOMRIGHT")
	local parent,offset=held:GetParent(),held.points[1][3]
	fire(held,"OnMouseDown")
	local long={}
	for i=1,40 do long[i]={text="Loaded text "..i} end

	entries,chart=long,true
	tool:Draw()
	assert(button(cmd.words)==held and held:GetParent()==parent and held.points[1][3]==offset and dock.vs==0)
	fire(held,"OnClick"); assert(hits==1,"unchanged anchored action lost its press")
	-- many verbs: the dock holds half the body at most and scrolls with the wheel
	for i=1,12 do extras[i]={"Take "..i,function() end} end
	key,chart="many",nil
	tool:Draw()
	assert(dock:GetHeight()<=tool.body:GetHeight()/2 and dock.child:GetHeight()>dock:GetHeight())
	dock.GetVerticalScrollRange=function() return dock.child:GetHeight()-dock:GetHeight() end
	dock.scripts.OnMouseWheel(dock,-1)
	assert(dock:GetVerticalScroll()>0,"the dock does not scroll")
	-- a press begun on a verb for one thing does nothing once the panel is another's, or its terms changed
	local stale=button(cmd.words)
	fire(stale,"OnMouseDown"); key="other"; fire(stale,"OnClick")
	assert(hits==1,"a verb acted for a thing no longer selected")
	stale=button(cmd.words); fire(stale,"OnMouseDown"); cmd.expect="new terms"; fire(stale,"OnClick")
	assert(hits==1 and button(cmd.words).changed,"a verb acted on changed terms, or did not say so")
	stale=button(cmd.words); fire(stale,"OnMouseDown"); fire(stale,"OnClick")
	assert(hits==2,"a verb on the thing selected lost its press")
	place.panel,place.items=panelWas,itemsWas
	-- the mailbox left with Send open: Send goes, the page back to what it was opened from
	tool:Home(); tool:Push(WC.MailPlaces.send); assert(tool:Top()==WC.MailPlaces.send)
	MAILOPEN=false; tool:Draw()
	assert(tool:Top()==WC.MailPlaces.inbox, "Send stayed open away from a mailbox")
	MAILOPEN=true
	tool:Home(); WC.Mouse = was
end
return out
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(counter.GAME)
    lua.execute(MAIL)
    luagame.gate(lua)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    lua.execute(re.search(r"(?ms)^(\s*)function WC\.Pointed\(.*?^\1end$", engine)[0])
    # the errands: one done at a mailbox with a button, one elsewhere, one at a mailbox done; their
    # state is Errands' own (WC.Errands.State: the offers block)
    lua.execute("local E = {} WC.Errands = E function E.Pressing() end function E.Where() end function E.Get() end "
                "function E.List() return { "
                "{ id = 7, text = 'Collect 3 sales', done = {}, place = { nearest = 'mailbox' }, press = { label = 'Collect', macro = '/run WCMailCollect()' } }, "
                "{ id = 8, text = 'Buy leather', done = {}, place = { nearest = 'auction' }, press = { label = 'Buy', macro = '/run WCAHBuy(1)' } }, "
                "{ id = 9, text = 'Done one', done = {}, doneAt = 1, place = { nearest = 'mailbox' }, press = { label = 'x', macro = '/run x()' } } } end")
    luagame.errands_offers(lua)
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(CORE, "Chart.lua"), os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "ToolPage.lua"), os.path.join(CORE, "ToolMouse.lua"), os.path.join(CORE, "Typing.lua"),
                 os.path.join(BAGS, "AuctionBuy.lua"), os.path.join(BAGS, "AuctionBuying.lua"),
                 os.path.join(BAGS, "MailPlaces.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("PAGE = CreateFrame('Frame') PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in counter.page_widths()))
    o = lua.execute(WALK)
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s:\n    got    %r\n    wanted %r" % (name, got, expect))

    want("away: the errands done at a mailbox, then what waits as last read", o["away"], "errand:7[ERRANDS],letter:1[LAST CHECKED]")
    want("away: an errand done at a mailbox does not press", o["away_errand_press"], False)
    want("away: the cursor starts on the errand, a live stop", o["away_chosen"], "errand:7")
    want("away: the errand live, saying Mailbox, its verb greyed with its word", o["away_errand_state"], "false|Mailbox|Not here")
    want("every draw of mail pages: no dim row chosen/lit/pressing, scroll shown", o["draw_rule"], "")
    want("at a mailbox: errands, Take all, the house's by kind, then the rest", o["inbox"],
         "errand:7[ERRANDS],all,"
         "mail:1:Horde Auction House:Auction successful: Light Leather[SOLD],"
         "mail:2:Horde Auction House:Auction won: Heavy Leather[BOUGHT],"
         "mail:3:Horde Auction House:Auction expired: Stranglekelp[CAME BACK],"
         "mail:4:Trader Joe:Your belt[MAIL],mail:5:Game Master:Restored,mail:6:Bank Alt:gold")
    want("Take all counts what Open All takes: no COD, no GM", (o["all_right"], o["all_detail"]), ("1345c", "4 items"))
    want("cross takes only the selected letter", o["letter_call"], "letter 6")
    want("Take all's press", (o["all_words"], o["all_call"]), ("Take all", "collect all"))
    want("a bought mail's side: what, how many, worth, the seller, each and paid; its chart", (o["side_bought"], o["side_bought_chart"]),
         ("BOUGHT=29 d|Units=20|Worth=3600c|Seller=Seller Sam|Each=200c|Paid=4000c", True))
    want("a mail of the house's with one item is its item's row; a letter with one attachment and a mail of several are no item's", o["mail_tips"], "item:3820,nil,nil")
    want("a sold mail's side: Blizzard's invoice in its order", o["side_sold"],
         "SOLD=29 d|Light Leather[10 1800c]|Buyer=Buyer Bo|Sale=1100c|Deposit=20c|Cut=-55c|Received=1065c")
    want("a sale pending: Coming and At", o["side_pending"],
         "SOLD=29 d|Light Leather[10 1800c]|Buyer=Buyer Bo|Sale=1100c|Deposit=20c|Cut=-55c|Coming=1065c|At=2:05 PM")
    want("a name two items share: its name and units alone", o["side_twin"].split("|")[1], "Twin[10 nil]")
    want("a return: what came back, its kind the head", o["side_back"], "EXPIRED=29 d|Units=3|Worth=600c")
    want("an outbid: its subject, what came back", o["side_outbid"], "OUTBID=29 d|Outbid on Tangy|Returned=250c")
    want("a canceled one says so", o["side_canceled"], "CANCELED=29 d|Units=3|Worth=600c")
    want("the letter's subject and text wrap inside the table", o["letter_wraps"], True)
    want("a letter: from, its subject, money, what it carries and a total, its text", o["side_letter"],
         "MAIL=30 d|From=Bank Alt|gold|Money=300c|ATTACHED|Light Leather[5 900c]|Silk Gloves[1 180c]|Total=1080c|LETTER|for the auction house")
    want("beside Take all, what it takes and what it leaves", o["all_preview"],
         "TAKES|Heavy Leather[20 nil]|Stranglekelp[3 nil]|Light Leather[5 nil]|Silk Gloves[1 nil]|Money[nil 1345c]|LEAVES|Trader Joe[nil COD 500c]|Game Master[nil GM]")
    want("an errand's cross is its own button", o["errand_button"], "WCToolCrossCounter")
    want("a COD mail in Inbox still opens to read/Return (not dim)", o["cod_dim"], False)
    want("a mail's page: its sender", o["mail_title"], "gold")
    want("its rows: money, each attachment, then its end", o["mail_rows"], "money,item:2[ATTACHED],item:7,end[MAIL]")
    want("money: Take", (o["money_words"], o["money_call"]), ("Take", "take gold money"))
    want("an attachment taken by its own cross", o["item_call"], "take gold 9997")
    want("a press that sent nothing says why on its row", o["item_said"], "Changed")
    want("Return is held, on the hold button", (o["end_words"], o["end_button"], o["end_hold"]), ("Return", "WCToolHoldCounter", 0.8))
    want("Return pressed, back to the inbox", (o["end_call"], o["after_return"]), ("return gold", "inbox"))
    want("a COD's attachment is paid by its press, on the secure button", (o["cod_words"], o["cod_button"]), ("Pay 500c", "WCToolHoldCounter"))
    want("a mail closed before the page's: the page follows its own up", o["followed"], "gold money,item:2[ATTACHED],item:7,end[MAIL]")
    want("the game closing the page's own mail closes it", o["closed_by_game"], "inbox")
    want("no press while the gold is short", o["cod_short"], True)
    want("each press of the mailbox's pages, a refusal planted: dim, no press, why where cross is said", o["rule_faults"], "")
    want("Delete where Blizzard's would", o["sold_end"], "Delete")
    want("a mail that left its place closes its page", (o["before_leaving"], o["left_place"]), ("Auction successful: Light Leather", "inbox"))
    want("the preview reads the whole mail, its letter too", o["preview_opened"], True)
    want("the Send page: To, Subject, Body each labelled, the slots, Money, Amount, Send", o["send_rows"],
         "to[TO],subject[SUBJECT],body[BODY],slots[ATTACHED],how[MONEY],amount,send[SEND]")
    want("Body is a text area, several lines tall; Subject a line", (o["body_area"], o["body_taller"]), (True, True))
    want("composing while the Send page shows (a bag item used goes into the mail)", o["composing"], True)
    want("To steps through this account's characters", o["to"], "Crafter Two")
    want("the slots: the first lit, the d-pad walks them", (o["slot_first"], o["slot_moved"]), (1, 2))
    want("Blizzard's cursor (the held item's place) stands on the lit slot, the whole view when it is out of it",
         (o["cursor_anchor"], o["spot_on_slot"], o["spot_out_of_view"]), (10, "BOTTOMLEFT scroll BOTTOMLEFT 61,200 36x36", "nil"))
    want("nothing held on an empty slot: no press, still a stop",o["slot_idle"], "nil false slots")
    want("an item held: cross puts it in the lit slot, on the page", (o["slot_words"], o["attach_call"], o["after_attach"]),
         ("Attach", "click 1", "send"))
    want("a filled slot shows its count and its item; held, cross swaps", (o["slot_filled"], o["block_filled"], o["swap_words"], o["swap_call"]),
         (20, "item:2318", "Swap", "click 1"))
    want("nothing held: cross takes it onto the cursor", (o["slot_filled_words"], o["take_call"]), ("Take", "click 1"))
    want("the panel's item kept through a take and a put, none on an empty slot",
         (o["block_taken"], o["block_put"], o["block_other"]), ("item:2318", "item:4234", "nil"))
    want("with the mouse a click or a drop on a slot is its press; none while dim",
         (o["mouse_click"], o["mouse_drop"], o["mouse_dim"]), ("click 3 3", "click 3", ""))
    want("postage and COD as the attachments change (removing last COD attachment zeroes money safely)", (o["cod_on"], o["panel_attached"], o["panel_none"]),
         (True, "Postage=60c|COD=5c", "Postage=30c|No COD attachment. No money will be sent. Money"))
    # the list-style attaching (an Attach place of bag items) is gone whole: its place, its model
    # calls and the notes that named it
    for base in ("addon", "tools"):
        for dirpath, _, files in os.walk(os.path.join(ROOT, base)):
            for f in files:
                if f.endswith((".lua", ".py")) and f != os.path.basename(__file__):
                    text = open(os.path.join(dirpath, f), encoding="utf-8", errors="replace").read()
                    for word in ("bagsPlace", "Mail.Attach(", "Mail.CanAttach", "Mail.Detach", "Attach's"):
                        if word in text:
                            problems.append("the Attach place's %s is still in %s" % (word, os.path.relpath(os.path.join(dirpath, f), ROOT)))
    want("down walks the slots' lines, then leaves them", (o["slot_down"], o["left_slots"]),
         ("slots:%d" % (1 + (o["a_line"] or 0)), "how"))
    want("COD with something attached", o["cod"], True)
    want("the amount set coin by coin", o["amount"], 1)
    want("Send is the player's press, held, on the secure button, its sum the postage under COD",
         (o["send_words"], o["send_button"], o["send_right"]), ("Send for 30c", "WCToolHoldCounter", "30c"))
    want("Send sends the draft", o["send_call"], "send Crafter Two 1 cod")
    want("leaving the Send page stops composing", o["composing_after"], False)
    if o["fits"]:
        problems.append("texts out of their room:\n    " + o["fits"].replace("\n", "\n    "))

    # real Mail.lua: after our own Send succeeds, draft.kept is set so the Send door reads "none"
    # while draft.to still remembers the recipient for the next mail's To field
    ml = luagame.runtime()
    ml.execute(r"""
        local events
        function CreateFrame()
            return {
                RegisterEvent = function(self, ev) self.evs = self.evs or {} self.evs[ev] = true end,
                SetScript = function(self, k, fn) if k == "OnEvent" then events = fn end end,
                Show = function() end, Hide = function() end,
            }
        end
        function FIRE(ev, a) if events then events(nil, ev, a) end end
        Enum = { PlayerInteractionType = { MailInfo = 17 } }
        ATTACHMENTS_MAX_SEND, ATTACHMENTS_MAX_RECEIVE = 12, 12
        MAX_COD_AMOUNT, COPPER_PER_GOLD = 10000, 10000
        GetTime = function() return 100 end
        time = function() return 1000 end
        GetMoney = function() return 100000 end
        GetInboxNumItems = function() return 0, 0 end
        HasSendMailItem = function() return false end
        GetSendMailPrice = function() return 30 end
        SetSendMailCOD = function() end
        SetSendMailMoney = function() end
        SendMail = function() end
        C_Mail = { IsCommandPending = function() return false end }
        WowCompanionMarketDB = {}
        WC = {
            Trade = { Me = function() return "Me" end, Record = function() return {} end },
            House = { Pays = function(t) return t end },
            Style = { HeadIndicator = function() end, RedrawHeadIndicators = function() end },
            Send = function() end, Say = function() end,
        }
    """)
    luagame.gate(ml)
    ml.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Mail.lua"), encoding="utf-8").read())
    ml.execute(r"""
        FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.MailInfo)
        WC.Mail.draft.to, WC.Mail.draft.subject = "Bank Alt", "Hello"
        local function doSend() return WC.Press("test", function() assert(WC.Mail.Send()) end) end
        doSend()
        FIRE("MAIL_SEND_SUCCESS")
    """)
    want("after our own Send succeeds: recipient kept for next To field, draft marked done (kept)",
         (ml.eval("WC.Mail.draft.to"), ml.eval("WC.Mail.draft.subject"), ml.eval("WC.Mail.draft.kept")),
         ("Bank Alt", "", True))

    # a sold item's id from its exact name, through the real item table
    items = luagame.runtime()
    for f in ("Items.lua", "Data.lua"):
        items.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Items", f), encoding="utf-8").read())
    want("the item table names Light Leather's one id", items.eval("table.concat(WowCompanionItems.Named('Light Leather'), ',')"), "2318")
    want("a name no item has: none", items.eval("#WowCompanionItems.Named('No Such Thing Here')"), 0)
    want("a name's part is no name", items.eval("#WowCompanionItems.Named('Light Leat')"), 0)

    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("mail places: errands, Take all, the house's mail first, a mail's takes, COD paid by its press, return and delete held")
    return 0


if __name__ == "__main__":
    sys.exit(main())
