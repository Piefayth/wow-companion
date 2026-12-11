"""The mailbox's places (MailPlaces.lua) on the Counter's stand-in game: Mail.lua's reads and presses
stood in for (MAIL), errands done at a mailbox, the page (PAGE) placed in the window's well; the
tool is the test's to make (tools/test_mail_places.py, tools/test_window_cross.py)."""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import harness_counter as counter  # noqa: E402 (its stand-in of the game and the window's widths)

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


def load():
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
                "{ id = 8, text = 'Buy leather', done = {}, place = { nearest = 'auction' }, press = { label = 'Buy', macro = '/run BuyLeather()' } }, "
                "{ id = 9, text = 'Done one', done = {}, doneAt = 1, place = { nearest = 'mailbox' }, press = { label = 'x', macro = '/run x()' } } } end")
    luagame.errands_offers(lua)
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(CORE, "Chart.lua"), os.path.join(CORE, "Lines.lua"), os.path.join(CORE, "MapView.lua"), os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "ToolPage.lua"), os.path.join(CORE, "ToolMouse.lua"), os.path.join(CORE, "Typing.lua"),
                 os.path.join(BAGS, "AuctionBuy.lua"), os.path.join(BAGS, "AuctionBuying.lua"),
                 os.path.join(BAGS, "MailPlaces.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    # money as plain copper, the tests' words for it; Style's own with its coin art kept as STYLE_MONEY
    lua.execute('STYLE_MONEY = WC.Style.Money WC.Style.Money = function(c) return math.floor(c) .. "c" end')
    lua.execute("PAGE = CreateFrame('Frame', nil, WELL) PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in counter.page_widths()))
    return lua
