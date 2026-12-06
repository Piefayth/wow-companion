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
  - every text in its room at the window's three sizes.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import test_auction_counter as counter  # noqa: E402 (its stand-in of the game and the window's widths)

ROOT = counter.ROOT
CORE, BAGS = counter.CORE, counter.BAGS

MAIL = r"""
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
MORE = 0
INBOX_ALL = {}
for i, m in ipairs(INBOX) do INBOX_ALL[i] = m end
ANSWER = nil -- what WC.Mail's presses answer: nil, true; else false and this
WC.Mail = {
	Open = function() return MAILOPEN end,
	Inbox = function()
		local out = {}
		for i, m in ipairs(INBOX) do m.index = i out[i] = m end
		return out, MORE
	end,
	Taking = function() return TAKING end,
	-- the presses' questions, as Mail.lua's: a refusal planted (CANT.collect, take, act, send, attach:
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
	CanAttach = function(bag, slot)
		if CANT.attach then return false, CANT.attach end
		if BAG[slot] and BAG[slot].isLocked then return false, "Locked" end
		return true
	end,
	Collect = function(pick) call(pick and "collect some" or "collect all") end,
	Take = function(m, it, onDone) call(("take %s %s"):format(m.subject, it and it.id or "money")) if ANSWER then return false, ANSWER end return true end,
	Return = function(m) call("return " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	Delete = function(m) call("delete " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	draft = { to = "", subject = "", body = "", money = 0, cod = false },
	Attached = function() return ATTACHED end,
	Attach = function(bag, slot, into) call(("attach %d %d %s"):format(bag, slot, tostring(into))) return true end,
	Detach = function(i) call("detach " .. i) end,
	Postage = function() return 30 end,
	Composing = function(on) COMPOSING = on end,
	Characters = function() return { "Bank Alt", "Crafter Two" } end,
	Send = function() call("send " .. WC.Mail.draft.to .. " " .. WC.Mail.draft.money .. (WC.Mail.draft.cod and " cod" or "")) return true end,
	Sending = function() return nil end,
	Waiting = function() return { rows = { { kind = "sold", id = 2318, name = "Light Leather", units = 10, money = 1045 } }, money = 1045, asOf = 0 } end,
	Text = function(m) m.opened = true return m.body end,
}
ATTACHED = {}
CANT = {}
WC.Market = WC.Market or {}
WC.Market.Open = WC.Market.Open or function() return nil end
NUM_BAG_SLOTS = 0
ATTACHMENTS_MAX_SEND = 12
BAG = { [1] = { itemID = 2318, stackCount = 20, itemName = "Light Leather", iconFileID = 2, hyperlink = "item:2318" },
	[2] = { itemID = 6948, stackCount = 1, itemName = "Hearthstone", isBound = true } }
C_Container = { GetContainerNumSlots = function() return 2 end, GetContainerItemInfo = function(_, slot) return BAG[slot] end }
C_Mail = { IsCODEnabled = function() return true end }
GetMoney = function() return GOLD end
-- the item table: one id for Light Leather's exact name
WowCompanionItems = { Named = function(name) return name == "Light Leather" and { 2318 } or name == "Twin" and { 1, 2 } or {} end }
GetTime = function() return 0 end
GetCVarBool = function() return false end
"""

WALK = r"""
-- the Counter's tool, as AuctionCounter.lua makes it, here with the Inbox as its home
local tool = WC.ToolPage(PAGE, WC.MailPlaces.inbox, "Counter", { "MAIL_TAKE", "MAIL_SEND", "ERRANDS_CHANGED" }, {})
WC.AuctionBuying = { tool = tool }
local pad = PAGE.pad
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local out = {}
local function rows()
	local t = {}
	for _, it in ipairs(tool.items) do t[#t + 1] = it.key .. (it.label and ("[" .. it.label .. "]") or "") end
	return table.concat(t, ",")
end
local function prompt(key)
	for _, p in ipairs(pad.prompts()) do if p[1] == key then return p[2] end end
end
local function choose(key) tool.chosen = key tool:Draw() end
local function item(key) for _, it in ipairs(tool.items) do if it.key == key then return it end end end
local fits = {}
local function fit()
	for _, w in ipairs(PAGE_WIDTHS) do
		for _, b in ipairs(FIT(tool, w)) do fits[#fits + 1] = b end
	end
end

-- away
tool:Draw()
out.away = rows()
out.away_errand_press = tool.PressOf(item("errand:7")) ~= nil
out.away_empty = tool:Top().empty
fit()

-- at a mailbox
MAILOPEN = true
tool:Draw()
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
pad.cross()
out.all_call = TAKECALLS()
fit()
-- the errand's own button
choose("errand:7")
out.errand_button = pad.crossButton()
-- the COD mail's row: dim with the gold short
GOLD = 100
tool:Draw()
out.cod_dim = item("mail:4:Trader Joe:Your belt").dim
GOLD = 100000

-- the preview: the whole mail, its letter last
choose("mail:6:Bank Alt:gold")
out.preview_opened = INBOX[6].opened == true
-- a mail with money and two attachments
choose("mail:6:Bank Alt:gold")
pad.cross()
out.mail_title = tool:Top().title
out.mail_rows = rows()
fit()
choose("money")
out.money_words = prompt("PAD1")
pad.cross()
out.money_call = TAKECALLS()
choose("item:7")
pad.cross()
out.item_call = TAKECALLS()
-- a press that sent nothing says why on its row
ANSWER = "Changed"
pad.cross()
TAKECALLS()
out.item_said = item("item:7").detail
ANSWER = nil
choose("end")
out.end_words, out.end_button = prompt("PAD1"), pad.crossButton()
out.end_hold = item("end").press.hold
item("end").press.fn(item("end"))
out.end_call = TAKECALLS()
out.after_return = tool:Top().id

-- the COD mail: Pay, on the secure button; no press while the gold is short; Delete where the mail allows it
choose("mail:4:Trader Joe:Your belt")
pad.cross()
choose("item:1")
out.cod_words, out.cod_button = prompt("PAD1"), pad.crossButton()
GOLD = 100
tool:Draw()
out.cod_short = tool.PressOf(item("item:1")) == nil and tool.list:RowOf("item:1").dim
GOLD = 100000
tool:Pop()
choose("mail:1:Horde Auction House:Auction successful: Light Leather")
pad.cross()
choose("end")
out.sold_end = prompt("PAD1")

-- the game closes a mail before the page's: the page follows its mail up one place; its own: closed
tool:Pop()
choose("mail:6:Bank Alt:gold")
pad.cross()
table.remove(INBOX, 2)
for _, fn in ipairs(BUS.MAIL_CLOSED_ITEM or {}) do fn(2) end
tool:Draw()
RUN_TIMERS()
out.followed = tool:Top().title .. " " .. rows()
for _, fn in ipairs(BUS.MAIL_CLOSED_ITEM or {}) do fn(5) end
RUN_TIMERS()
out.closed_by_game = tool:Top().id
INBOX = INBOX_ALL
-- the mail leaves its place with no word from the game (a mail come in at the top): its page closes
tool:Draw()
choose("mail:1:Horde Auction House:Auction successful: Light Leather")
pad.cross()
out.before_leaving = tool:Top().title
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
-- the slots: the d-pad walks them, cross on an empty one picks from the bags into it
choose("slots")
out.slot_first = item("slots").slots.active
pad.move(1, 0)
out.slot_moved = item("slots").slots.active
pad.move(-1, 0)
out.slot_words = prompt("PAD1")
pad.cross()
out.bag_rows = rows()
choose("bag:0:1")
pad.cross()
out.attach_call, out.after_attach = TAKECALLS(), tool:Top().id
-- a filled slot: cross takes it back; COD offered with something attached
ATTACHED = { { slot = 1, id = 2318, name = "Light Leather", n = 20, icon = 2 } }
tool:Draw()
out.slot_filled = item("slots").slots.items[1] and item("slots").slots.items[1].count
choose("slots")
out.slot_filled_words = prompt("PAD1")
pad.cross()
out.detach_call = TAKECALLS()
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
pad.cross()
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

-- The one rule (ToolPage's cant: "dim means can't act now"): for each press of the mailbox's pages,
-- a refusal planted (a word from the press's own question): its row is dim, cross is no button and no
-- press, the legend says the word, dim, in the press's place; unplanted, the press is back
do
	local faults = {}
	local function holds(name, key, what, word)
		CANT[what] = word
		choose(key)
		local it, row = item(key), tool.list:RowOf(key)
		if not it then
			local keys = {}
			for _, x in ipairs(tool.items) do keys[#keys + 1] = x.key end
			faults[#faults + 1] = name .. ": no row " .. key .. " on " .. tool:Top().id .. " (" .. table.concat(keys, ",") .. ")"
			CANT[what] = nil
			return
		end
		local said, dim
		for _, p in ipairs(pad.prompts()) do if p[1] == "PAD1" then said, dim = p[2], p.dim == true and p.cant == true end end
		TAKECALLS()
		pad.cross()
		if not (row and row.dim) then faults[#faults + 1] = name .. ": its row is not dim" end
		if tool.PressOf(it) or pad.crossButton() then faults[#faults + 1] = name .. ": its row still has a press" end
		if TAKECALLS() ~= "" then faults[#faults + 1] = name .. ": cross acted" end
		if not (said == word and dim) then faults[#faults + 1] = ("%s: the legend says %s, wanted %s, dim"):format(name, tostring(said), word) end
		CANT[what] = nil
		choose(key)
		if not tool.PressOf(item(key)) or tool.list:RowOf(key).dim then faults[#faults + 1] = name .. ": unplanted, no press again" end
	end
	MAILOPEN, GOLD, TAKING = true, 100000, nil
	INBOX = {}
	for i, m in ipairs(INBOX_ALL) do INBOX[i] = m end
	tool:Home()
	holds("Take all", "all", "collect", "Busy")
	choose("mail:7:Bank Alt:gold")
	pad.cross()
	holds("a mail's money", "money", "take", "Busy")
	holds("a mail's item", "item:7", "take", "Bags full")
	holds("Return", "end", "act", "Busy")
	tool:Home()
	-- a COD past the gold: its item's row
	choose("mail:5:Trader Joe:Your belt")
	pad.cross()
	GOLD = 100
	choose("item:1")
	if not (item("item:1") and tool.list:RowOf("item:1")) then faults[#faults + 1] = "a COD past the gold: no row on " .. tool:Top().id
	elseif not tool.list:RowOf("item:1").dim or tool.PressOf(item("item:1")) then faults[#faults + 1] = "a COD past the gold: its row lit or pressing" end
	GOLD = 100000
	tool:Home()
	-- Send, and an item to attach
	tool:Push(WC.MailPlaces.send)
	WC.Mail.draft.to = "Bank Alt"
	holds("Send", "send", "send", "Busy")
	choose("slots")
	pad.cross()
	holds("Attach", "bag:0:1", "attach", "Full")
	WC.Mail.draft.to = ""
	tool:Home()
	out.rule_faults = table.concat(faults, "; ")
end
out.fits = table.concat(fits, "\n")
return out
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(counter.GAME)
    lua.execute(MAIL)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    # the errands: one done at a mailbox with a button, one elsewhere, one at a mailbox done; their
    # press and failed words are Errands' own (E.PressOf, E.FailedWords)
    errands = open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "Errands.lua"), encoding="utf-8").read()
    lua.execute("local E = {} WC.Errands = E function E.Pressing() end "
                "function E.List() return { "
                "{ id = 7, text = 'Collect 3 sales', done = {}, place = { nearest = 'mailbox' }, press = { label = 'Collect', macro = '/run WCMailCollect()' } }, "
                "{ id = 8, text = 'Buy leather', done = {}, place = { nearest = 'auction' }, press = { label = 'Buy', macro = '/run WCAHBuy(1)' } }, "
                "{ id = 9, text = 'Done one', done = {}, doneAt = 1, place = { nearest = 'mailbox' }, press = { label = 'x', macro = '/run x()' } } } end")
    for name in ("PressOf", "CanPress", "FailedWhy", "FailedWords"):
        fn = re.search(r"(?ms)^function E\.%s\(.*?^end$" % name, errands)
        if not fn:
            sys.exit("E.%s not found in Errands.lua" % name)
        lua.execute("local E = WC.Errands " + fn.group(0))
    for path in (os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(CORE, "Chart.lua"), os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "ToolPage.lua"), os.path.join(CORE, "Typing.lua"),
                 os.path.join(BAGS, "MailPlaces.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("PAGE = CreateFrame('Frame') PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in counter.page_widths()))
    o = lua.execute(WALK)
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s:\n    got    %r\n    wanted %r" % (name, got, expect))

    want("away: the errands done at a mailbox, then what waits as last read", o["away"], "errand:7[ERRANDS],waiting:1[SOLD]")
    want("away: an errand done at a mailbox does not press", o["away_errand_press"], False)
    want("at a mailbox: errands, Take all, the house's by kind, then the rest", o["inbox"],
         "errand:7[ERRANDS],all,"
         "mail:1:Horde Auction House:Auction successful: Light Leather[SOLD],"
         "mail:2:Horde Auction House:Auction won: Heavy Leather[BOUGHT],"
         "mail:3:Horde Auction House:Auction expired: Stranglekelp[CAME BACK],"
         "mail:4:Trader Joe:Your belt[MAIL],mail:5:Game Master:Restored,mail:6:Bank Alt:gold")
    want("Take all counts what Open All takes: no COD, no GM", (o["all_right"], o["all_detail"]), ("1345c", "4 items"))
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
    want("a COD mail is dim while the gold is short", o["cod_dim"], True)
    want("a mail's page: its sender", o["mail_title"], "Bank Alt")
    want("its rows: money, each attachment, then its end", o["mail_rows"], "money,item:2[ATTACHED],item:7,end[MAIL]")
    want("money: Take", (o["money_words"], o["money_call"]), ("Take", "take gold money"))
    want("an attachment taken by its own cross", o["item_call"], "take gold 9997")
    want("a press that sent nothing says why on its row", o["item_said"], "Changed")
    want("Return is held, on the hold button", (o["end_words"], o["end_button"], o["end_hold"]), ("Return", "WCToolHoldCounter", 0.8))
    want("Return pressed, back to the inbox", (o["end_call"], o["after_return"]), ("return gold", "inbox"))
    want("a COD's attachment is paid by its press, on the secure button", (o["cod_words"], o["cod_button"]), ("Pay 500c", "WCToolHoldCounter"))
    want("a mail closed before the page's: the page follows its own up", o["followed"], "Bank Alt money,item:2[ATTACHED],item:7,end[MAIL]")
    want("the game closing the page's own mail closes it", o["closed_by_game"], "inbox")
    want("no press while the gold is short", o["cod_short"], True)
    want("each press of the mailbox's pages, a refusal planted: dim, no press, why where cross is said", o["rule_faults"], "")
    want("Delete where Blizzard's would", o["sold_end"], "Delete")
    want("a mail that left its place closes its page", (o["before_leaving"], o["left_place"]), ("Light Leather", "inbox"))
    want("the preview reads the whole mail, its letter too", o["preview_opened"], True)
    want("the Send page: To, Subject, Body each labelled, the slots, Money, Amount, Send", o["send_rows"],
         "to[TO],subject[SUBJECT],body[BODY],slots[ATTACHED],how[MONEY],amount,send[SEND]")
    want("Body is a text area, several lines tall; Subject a line", (o["body_area"], o["body_taller"]), (True, True))
    want("composing while the Send page shows (a bag item used goes into the mail)", o["composing"], True)
    want("To steps through this account's characters", o["to"], "Crafter Two")
    want("the slots: the first lit, the d-pad walks them", (o["slot_first"], o["slot_moved"]), (1, 2))
    want("an empty slot's cross picks from the bags", (o["slot_words"], o["bag_rows"]), ("Attach", "bag:0:1"))
    want("into that slot, and back", (o["attach_call"], o["after_attach"]), ("attach 0 1 1", "send"))
    want("a filled slot shows its count and its cross takes it back", (o["slot_filled"], o["slot_filled_words"], o["detach_call"]),
         (20, "Remove", "detach 1"))
    want("down walks the slots' lines, then leaves them", (o["slot_down"], o["left_slots"]),
         ("slots:%d" % (1 + (o["a_line"] or 0)), "how"))
    want("COD with something attached", o["cod"], True)
    want("the amount set coin by coin", o["amount"], 1)
    want("Send is the player's press, held, on the secure button, its sum the postage under COD",
         (o["send_words"], o["send_button"], o["send_right"]), ("Send", "WCToolHoldCounter", "30c"))
    want("Send sends the draft", o["send_call"], "send Crafter Two 1 cod")
    want("leaving the Send page stops composing", o["composing_after"], False)
    if o["fits"]:
        problems.append("texts out of their room:\n    " + o["fits"].replace("\n", "\n    "))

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
