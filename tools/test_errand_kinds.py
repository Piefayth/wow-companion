"""An errand's done kinds (python -I tools/guard.py tools/test_errand_kinds.py; needs lupa).

Loads the real Errands.lua on a stand-in of the game and holds its one table of kinds to what
reads it: an errand with no `done` is refused with every kind named; each kind's wrong shape is
refused with its own words and its right shape accepted; the events registered are the kinds'
own; a visit is seen at the window it names and a point reached on the two-second look; every
change (an errand added, edited, removed, done) is told on the bus as ERRANDS_CHANGED, which what
shows the errands draws from; a step's press is the errand's: the auction house's press it runs is
identified by its errand ID, its failure (AH_PRESS_FAILED) kept on the errand with why, open, in
E.List() and the export, until it is pressed again or done, and what it buys counts toward it first;
a cancel is done as each listing it names leaves the house (what the record already ended had at
Add, a listing of another item refused), its progress in the export; what a step takes out of the
mail is done by what the bags hold, however it was taken (no press of ours needed);
and every kind appears as a JSON key in the agents' rules (agent/*.md),
so a kind the agents cannot learn of fails here.
"""
import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import test_post  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FILE = os.path.join(ROOT, "addon", "WowCompanion_Errands", "Errands.lua")

GAME = r"""
EVENTS, SCRIPTS, HEARS, MODULES = {}, {}, {}, {}
date = date or os.date
function CreateFrame()
	local scripts = next(SCRIPTS) and {} or SCRIPTS
	return {
		Hide = function() end, Show = function() end,
		RegisterEvent = function(_, ev) EVENTS[ev] = true end,
		SetScript = function(_, k, f) scripts[k] = f end,
	}
end
WowCompanionErrandsDB = {}
SENT = {}
NPC, MAP, LEVEL, HERE = 0, 1, 10, { 1, 0, 0 }
LISTINGS = { { auction = 900, id = 26, status = "active" } }
GONE = { [800] = "cancelled", [803] = "expired", [804] = "unlisted" }
WC = {
	Saved = function(_, name) _G[name] = _G[name] or {} end,
	Module = function()
		local m = { Event = function(_, ev, fn) HEARS[ev] = fn end, On = function(_, msg, fn) HEARS[msg] = fn end }
		MODULES[#MODULES + 1] = m
		return m
	end,
	Send = function(msg) SENT[msg] = (SENT[msg] or 0) + 1 end,
	Export = { Section = function(_, fn) EXPORT = fn end },
	-- the player's listings as the house last sent them, and how each listing that left did (Trade.Gone)
	Trade = { Listings = function() return LISTINGS end, Gone = function(auction) return GONE[auction] end },
	Say = function() end,
	Safely = function(_, f) return f() end,
	Market = { Latest = function() return nil end, Open = function() return nil end },
	Provide = function() end,
	Use = function(cap)
		if cap == "nav" then
			return {
				here = function() return HERE[1], HERE[2], HERE[3] end,
				world = function(map, x, y) return map, x, y end,
			}
		end
	end,
}
C_Timer = { After = function() end }
function UnitFullName() return "Tester", "Realm" end
function GetNormalizedRealmName() return "Realm" end
function UnitGUID(unit) if unit == "npc" and NPC > 0 then return "Creature-0-0-0-0-" .. NPC .. "-0" end end
function UnitLevel() return LEVEL end
function UnitFactionGroup() return "Horde" end
function GetProfessions() return 1, nil, 2, 3, 4 end
function GetProfessionInfo(i) return ({"Skinning", "Cooking", "First Aid", "Fishing"})[i], nil, 50, 300 end
function InCombatLockdown() return false end
function GetTime() return 0 end
function tContains(t, v) for _, x in ipairs(t) do if x == v then return true end end end
function strsplit(sep, s)
	local out = {}
	for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%-", "%%-")) do out[#out + 1] = part end
	return unpack(out)
end
time = os.time
NUM_BAG_SLOTS = 0
GetInventoryItemID = function() end
C_Item = { GetItemInfoInstant = function(id) return id < 100000 and id or nil end, GetItemCount = function() return 0 end }
C_Map = {
	GetMapInfo = function(id) if id < 5000 then return { name = "map " .. id, parentMapID = 0 } end end,
	GetBestMapForUnit = function() return MAP end,
}
C_TradeSkillUI = { GetTradeSkillDisplayName = function() return "?" end }
C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetLogIndexForQuestID = function() end, IsComplete = function() return false end }
C_Spell = { GetSpellInfo = function(id) return id < 100000 and {} or nil end }
C_SpellBook = { IsSpellKnown = function() return false end }
Enum = { SpellBookSpellBank = { Player = 0 } }
C_CurrencyInfo = { GetCurrencyInfo = function(id) if id < 5000 then return { quantity = 0 } end end }
"""

# each kind: a wrong shape (refused with words naming the kind) and a right one not yet true
CASES = {
    "have": ("{ item = 'x' }", "{ item = 25, count = 2 }"),
    "collected": ("{ source = 'all' }", "{ source = 'auction' }"),
    "bid": ("{ auction = 60, item = 25, amount = 1.5 }", "{ auction = 60, item = 25, amount = 99 }"),
    "bought": ("{ item = 25 }", "{ items = { 25, 26 }, limit = 90 }"),
    "posted": ("{ item = 25, count = 3 }", "{ item = 25, count = 3, each = 97, length = 2 }"),
    "visit": ("{ npc = 3, kind = 'mailbox' }", "{ npc = 3, kind = 'merchant' }"),
    "reach": ("{ map = 1, x = 500, y = 2 }", "{ map = 1, x = 50, y = 50, r = 10 }"),
    "quest": ("{ id = 7, state = 'begun' }", "{ id = 7 }"),
    "level": ("1", "20"),
    "skill": ("{ name = 'Juggling', rank = 1 }", "{ name = 'Skinning', rank = 100 }"),
    "known": ("{ spell = 999999 }", "{ spell = 133 }"),
    "scanned": ("{ house = 1 }", "{ house = 'Horde' }"),
    "sent": ("{ to = 'Bank Alt' }", "{ to = 'Bank Alt', items = { [25] = 20 } }"),
    "currency": ("{ id = 9999, count = 1 }", "{ id = 3402, count = 5 }"),
    "cancelled": ("{ item = 25 }", "{ item = 25, auctions = { 701, 702 } }"),
}


def load_errands(lua):
    for name in ("LiveValue", "Aim"):
        with open(os.path.join(ROOT, "addon", "WowCompanion", name + ".lua"), encoding="utf-8") as source:
            lua.execute(source.read())
    for file in (FILE, os.path.join(os.path.dirname(FILE), "Route.lua")):
        with open(file, encoding="utf-8") as source:
            lua.execute(source.read())


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    lua.execute("""
        local use = WC.Use
        WC.Use = function(cap)
            local impl = use(cap)
            if cap == "nav" then
                impl.aim = function(_, x) arrow = x return "accepted" end
                impl.release = function() arrow = nil end
            end
            return impl
        end
        WC.Has = function(cap, method) return (WC.Use(cap) or {})[method] end
    """)
    load_errands(lua)
    lua.execute("""
        local E = WC.Errands
        MODULES[1]:Enable()
        local id = E.Add{ text="guidance", plan="Test", done={level=50}, place={map=1,x=1,y=2} }
        local e = E.Get(id)
        E.Aim(e)
        assert(E.Following() == "Test" and arrow == 1)
        E.Edit(id, {place={map=1,x=25,y=2}})
        assert(arrow == 25, "edited errand left the arrow at its old point")
        e.place = {map=1,x=30,y=2}
        arrow = nil
        HEARS.PLAYER_LOGIN()
        assert(arrow == 30, "login restored yesterday's errand coordinates")
        WC.Aim.Set("Panel", "spot", {{map=1,x=88,y=5}}, "Camp")
        assert(not E.Following(), "former owner still marked FOLLOWING")
        arrow = nil
        HEARS.PLAYER_LOGIN()
        SCRIPTS.OnEvent(nil, "PLAYER_LOGIN")
        assert(arrow == 88, "Errands took the panel's destination on login")
        E.Aim(e)
        E.Remove(id)
        assert(not arrow and not WC.Aim.Holds("errands"), "removed errand kept the arrow")
    """)
    fails = []

    def want(what, got, expect):
        if got != expect:
            fails.append(f"{what}: {got!r}, wanted {expect!r}")

    add = lua.eval("function(done) local id, why = WC.Errands.Add{ text = done, done = loadstring('return ' .. done)() } return id or false, why or false end")
    _, why = add("{}")
    listed = re.search(r"\((.*)\)$", why or "")
    kinds = listed.group(1).split(", ") if listed else []
    want("the no-done refusal names every kind", sorted(kinds), sorted(CASES))

    for kind, (wrong, right) in CASES.items():
        _, why = add(f"{{ {kind} = {wrong} }}")
        if not (why and why.startswith(kind)):
            fails.append(f"{kind}'s wrong shape {wrong}: {why!r}")
        id_, why = add(f"{{ {kind} = {right} }}")
        if not id_:
            fails.append(f"{kind}'s right shape {right} refused: {why!r}")

    for ev in ("PLAYER_LOGIN", "BAG_UPDATE_DELAYED", "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED",
               "MERCHANT_SHOW", "BANKFRAME_OPENED", "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA"):
        if not lua.eval(f"EVENTS.{ev}"):
            fails.append(f"{ev} not registered")
    want("TICK is no game event", lua.eval("EVENTS.TICK"), None)

    def open_kinds():
        return [re.match(r"\{ (\w+)", e.text).group(1) for e in lua.eval("WC.Errands.List()").values()]

    for name in ("Cooking", "First Aid", "Fishing"):
        want(name, lua.globals().WC.Errands.SkillRank(name), 50)
    lua.execute("""
        local guid, secret = UnitGUID, {}
        issecretvalue = function(v) return v == secret end
        UnitGUID = function() return secret end
        SCRIPTS.OnEvent(nil, "MERCHANT_SHOW")
        UnitGUID = guid
    """)
    want("a secret GUID leaves the visit open", "visit" in open_kinds(), True)
    # a merchant window with another NPC sees nothing; with the visit's NPC it is done
    lua.execute("NPC = 4 SCRIPTS.OnEvent(nil, 'MERCHANT_SHOW')")
    want("a visit to another NPC", "visit" in open_kinds(), True)
    lua.execute("NPC = 3 SCRIPTS.OnEvent(nil, 'MERCHANT_SHOW')")
    want("a visit to its NPC", "visit" in open_kinds(), False)
    # the point reached is seen on the two-second look
    lua.execute("HERE = { 1, 52, 50 } SCRIPTS.OnUpdate(nil, 2.5)")
    want("a point reached", "reach" in open_kinds(), False)
    lua.execute("LEVEL = 20 SCRIPTS.OnEvent(nil, 'PLAYER_LEVEL_UP')")
    want("a level reached", "level" in open_kinds(), False)

    def told(what, code):
        before = lua.eval("SENT.ERRANDS_CHANGED or 0")
        lua.execute(code)
        if lua.eval("SENT.ERRANDS_CHANGED or 0") <= before:
            fails.append(f"{what} sends no ERRANDS_CHANGED: a page showing the errands is never drawn again")

    told("an errand added", "WC.Errands.Add{ text = 'told', done = { level = 30 } }")
    told("an errand edited", "WC.Errands.Edit('told', { text = 'told again' })")
    told("an errand removed", "WC.Errands.Remove('told again')")
    lua.execute("WC.Errands.Add{ text = 'done soon', done = { level = 30 } }")
    told("an errand done", "LEVEL = 30 SCRIPTS.OnEvent(nil, 'PLAYER_LEVEL_UP')")

    # a step's press and what became of it
    lua.execute("for _, m in ipairs(MODULES) do if m.Enable then m:Enable() end end")
    lua.execute("""
MEAT = WC.Errands.Add{ text = 'Buy 200 Big Bear Meat', done = { bought = { item = 3730, count = 200, limit = 149, house = 'Horde' } } }
OTHER = WC.Errands.Add{ text = 'Buy 200 more', done = { bought = { item = 3730, count = 200 } } }
""")
    lua.execute("""
        local E = WC.Errands
        local id = assert(E.Add{ text = 'Bid', done = { bid = { auction = 700, item = 25, amount = 100 } } })
        local receipt = HEARS.AH_LISTING_TAKEN
        for _, r in ipairs({ { auction=701, id=25, total=100 }, { auction=700, id=26, total=100 },
            { auction=700, id=25, total=101, ev='bought' }, { auction=700, id=25, total=75, ev='bid' } }) do
            receipt(r)
            assert(not E.Get(id).doneAt)
        end
        receipt({ auction=700, id=25, total=100, ev='bid' })
        assert(E.Get(id).doneAt)
        id = assert(E.Add{ text='Buyout', done={ bid={ auction=701, item=25, amount=100 } } })
        receipt({ auction=701, id=25, total=75, ev='bought' })
        assert(E.Get(id).doneAt)
    """)
    # a buy's, a post's and a cancel's press is its own, made from its terms: one given is refused
    for kind, done in (("bought", "{ item = 3730, count = 5 }"), ("posted", "{ item = 25, count = 3, each = 97, length = 2 }"),
                       ("cancelled", "{ item = 25, auctions = { 990 } }")):
        _, why = lua.eval("function() local id, why = WC.Errands.Add{ text = 'pressed', done = { %s = %s }, "
                          "press = { label = 'Do', macro = '/run DoIt()' } } return id, why end" % (kind, done))()
        want(f"a {kind} errand given a press", why, "an errand makes its own press; give its terms")
    # an errand saved in the old shape (its terms a macro's, or a post with none) is dropped at login, said
    lua.execute("""
SAID = {}
local say = WC.Say
WC.Say = function(text) SAID[#SAID + 1] = text end
local items = WowCompanionErrandsDB.account.items
items[#items + 1] = { id = 9001, added = 0, text = 'Old buy', done = { bought = { item = 3730, count = 5, got = 0 } },
	press = { label = 'Buy', macro = '/run old_buy()' } }
items[#items + 1] = { id = 9002, added = 0, text = 'Old post', done = { posted = { item = 25, count = 3, got = 0 } } }
items[#items + 1] = { id = 9003, added = 0, text = 'Old collect', done = { have = { item = 25, count = 9 } },
	press = { label = 'Collect', macro = '/run old_collect()' } }
WC.Mail = { Open = function() return true end }
local E = WC.Errands
local send = assert(E.Add{ text = 'Send the old buy', needs = 9001, done = { sent = { to = 'Bank Alt', money = 1 } },
    place = { nearest = 'mailbox' } })
assert(E.State(E.Get(send)).need == 'Wait')
SCRIPTS.OnEvent(nil, 'PLAYER_LOGIN')
local state = E.State(E.Get(send))
assert(state.need == 'Wait' and not state.press and state.words:find('9001'), 'missing buy released its send')
WC.Say = say
""")
    want("old macro errands dropped",
         lua.eval("(WC.Errands.Get(9001) == nil) and (WC.Errands.Get(9002) == nil) and (WC.Errands.Get(9003) == nil)"), True)
    want("each drop said", sorted(lua.eval("table.concat(SAID, '|')").split("|")),
         ["Errand dropped, its terms were a macro's (add it again): Old buy", "Errand dropped, its terms were a macro's (add it again): Old collect", "Errand dropped, its terms were a macro's (add it again): Old post"])
    lua.execute("WC.Errands.Pressing(WC.Errands.Get(MEAT))")
    lua.execute("HEARS.AH_BOUGHT(3730, 1, MEAT, 'Neutral')")
    want("a purchase at another house cannot fill the order", lua.eval("WC.Errands.Get(MEAT).done.bought.got"), 0)
    told("a step's press failed", "HEARS.AH_PRESS_FAILED(MEAT, '200 quoted at 1s77c each, limit 1s49c')")
    want("the failure kept on the errand", lua.eval("WC.Errands.Get(MEAT).failed and WC.Errands.Get(MEAT).failed.why"),
         "200 quoted at 1s77c each, limit 1s49c")
    want("the failed errand still in E.List()", lua.eval("(function() for _, e in ipairs(WC.Errands.List()) do if e.id == MEAT then return true end end return false end)()"), True)
    exported = lua.eval("(function() local out = {} EXPORT(function(l) out[#out + 1] = l end) return table.concat(out, '\\n') end)()")
    if not re.search(r"Buy 200 Big Bear Meat.*FAILED \d\d:\d\d: 200 quoted at 1s77c each, limit 1s49c", exported or ""):
        fails.append(f"the export does not say the failure on its errand: {exported!r}")
    lua.execute("HEARS.AH_PRESS_FAILED(nil, 'a press no errand made')")
    want("a press no errand made fails no errand", lua.eval("WC.Errands.Get(OTHER).failed"), None)
    told("a failed step pressed again", "WC.Errands.Pressing(WC.Errands.Get(MEAT))")
    want("pressed again, its failure goes", lua.eval("WC.Errands.Get(MEAT).failed"), None)
    lua.execute("HEARS.AH_PRESS_FAILED(MEAT, 'not 200 listed')")
    lua.execute("HEARS.AH_BOUGHT(3730, 200, MEAT, 'Horde')")
    want("bought counts toward the errand that pressed", lua.eval("WC.Errands.Get(MEAT).doneAt ~= nil"), True)
    want("its failure goes when it is done", lua.eval("WC.Errands.Get(MEAT).failed"), None)
    want("the unrestricted order receives only the neutral purchase", lua.eval("WC.Errands.Get(OTHER).done.bought.got"), 1)

    lua.execute("""
        local E = WC.Errands
        local id = assert(E.Add{ text = "Buy and post", done = {
            bought = { item = 25, count = 1 }, posted = { item = 25, count = 1, each = 100, length = 2 } } })
        HEARS.AH_BOUGHT(25, 1, id)
        local step = E.Get(id)
        assert(not step.doneAt and E.Progress(step).kind == "posted", "finished buy stranded its post")
        local open, count = WC.Market.Open, C_Item.GetItemCount
        WC.Market.Open, C_Item.GetItemCount = function() return "Horde" end, function() return 1 end
        WC.Trade.PostQuote = function() return "Ready", 1, "item:25" end
        WC.Trade.Lengths = function() return { "2 hours", "8 hours", "24 hours" } end
        WC.Style = { Money = tostring }
        assert(E.State(step).press.words:find("^Post "))
        WC.Market.Open, C_Item.GetItemCount = open, count
    """)

    # Deliver the real post model's bus messages to Errands, including unassigned receipts.
    _, seller = test_post.fresh_world(lua)
    lua.globals().seller = seller
    lua.execute("""
        local E = WC.Errands
        local id = assert(E.Add{ text = "Post wings", done = {
            posted = { item = 2672, count = 1, each = 5000, length = 3, bid = 3000 } } })
        seller.set("status", 1)
        local function post(each, length, bid)
            local start = #seller.sent
            seller.press(2672, 1, each, length, false, bid)
            seller.event("AUCTION_HOUSE_AUCTION_CREATED", start + 1)
            for i = start + 1, #seller.sent do
                local msg = seller.sent[i]
                if msg[1] == "AUCTION_POSTED" then HEARS.AUCTION_POSTED(unpack(msg, 2)) end
            end
        end
        post(5000, 1, 3000)
        post(5001, 3, 3000)
        post(5000, 3, nil)
        assert(E.Get(id).done.posted.got == 0, "a receipt on different terms counted")
        post(5000, 3, 3000)
        assert(E.Get(id).doneAt, "a receipt on the requested terms did not count")
    """)

    # a mail sent: counted toward the errand sending to that name, any case; done when all has gone
    lua.execute("MAILED = WC.Errands.Add{ text = 'Mail leather to the bank', done = { sent = { to = 'Mule Alt', items = { [25] = 20 }, money = 100 } }, "
                "place = { nearest = 'mailbox' } }")
    lua.execute("HEARS.MAIL_SENT({ to = 'mule alt', items = { [25] = 12 }, money = 100 })")
    want("a part sent: not done", lua.eval("WC.Errands.Get(MAILED).doneAt"), None)
    lua.execute("HEARS.MAIL_SENT({ to = 'Someone Else', items = { [25] = 8 }, money = 0 })")
    want("a send to another name counts nothing", lua.eval("WC.Errands.Get(MAILED).doneAt"), None)
    lua.execute("HEARS.MAIL_SENT({ to = 'Mule Alt', items = { [25] = 8 }, money = 0 })")
    want("all of it sent: done", lua.eval("WC.Errands.Get(MAILED).doneAt ~= nil"), True)
    # one send's units counted once: two errands to one name share it, never both ticked by it
    lua.execute("ONE = WC.Errands.Add{ text = 'a', done = { sent = { to = 'Pack Alt', items = { [25] = 5 } } } } "
                "TWO = WC.Errands.Add{ text = 'b', done = { sent = { to = 'Pack Alt', items = { [25] = 5 } } } } "
                "HEARS.MAIL_SENT({ to = 'Pack Alt', items = { [25] = 5 }, money = 0 })")
    want("one send of 5 does one errand of 5, not both", lua.eval("(WC.Errands.Get(ONE).doneAt ~= nil) ~= (WC.Errands.Get(TWO).doneAt ~= nil)"), True)

    # a cancel: what Trade says already left (cancelled, expired, unlisted) is had, a listing of another item
    # refused; done as each listing named leaves the house (AH_GONE), however it left, whoever's press it was
    _, why = add("{ cancelled = { item = 25, auctions = { 800 } } }")
    want("a listing the record has cancelled: already done", why, "already done now: it would vanish at once")
    _, why = add("{ cancelled = { item = 25, auctions = { 803, 804 } } }")
    want("listings the record has expired and unlisted: already done", why, "already done now: it would vanish at once")
    _, why = add("{ cancelled = { item = 25, auctions = { 900 } } }")
    want("a listing of another item refused", why, "cancelled: auction 900 is a listing of item 26")
    lua.execute("TAKE = WC.Errands.Add{ text = 'Take down the leather', done = { cancelled = { item = 25, auctions = { 800, 801, 802, 805 } } } }")
    want("its progress: the record's cancel had", lua.eval(
        "(function() local p = WC.Errands.Progress(WC.Errands.Get(TAKE)) return p.kind .. ' ' .. p.got .. '/' .. p.of .. ' ' .. p.item end)()"),
        "cancelled 1/4 25")
    lua.execute("HEARS.AH_GONE(801, 25, 'cancelled', nil) HEARS.AH_GONE(999, 25, 'cancelled', TAKE)")
    exported = lua.eval("(function() local out = {} EXPORT(function(l) out[#out + 1] = l end) return table.concat(out, '\\n') end)()")
    if not re.search(r"Take down the leather  \[done: cancelled 2/4\]", exported or ""):
        fails.append(f"the export does not say the cancel's progress: {exported!r}")
    lua.execute("HEARS.AH_PRESS_FAILED(TAKE, 'refused by the house (error 7)')")
    want("a cancel's failure kept on its errand", lua.eval("WC.Errands.Get(TAKE).failed.why"), "refused by the house (error 7)")
    lua.execute("HEARS.AH_GONE(805, 25, 'unlisted')")
    want("a listing sold out (unlisted) had, one still up", lua.eval("WC.Errands.Progress(WC.Errands.Get(TAKE)).got"), 3)
    told("the last listing expired", "HEARS.AH_GONE(802, 25, 'expired')")
    want("every listing off the house: done, its failure gone",
         lua.eval("WC.Errands.Get(TAKE).doneAt ~= nil and WC.Errands.Get(TAKE).failed == nil"), True)

    # taken out of the mail by any means (Blizzard's Open All Mail, the Inbox's Take all, a letter at a
    # time): a carry list and a collect's count are done by what the bags hold, their presses never run
    lua.execute("""
BAGS = {}
C_Item.GetItemCount = function(id) return BAGS[id] or 0 end
CARRY = WC.Errands.Add{ text = 'Carry the kit', place = { nearest = 'mailbox' }, done = { have = { items = { 30, 31 }, mail = 'items' } } }
HAUL = WC.Errands.Add{ text = 'Collect the leather', place = { nearest = 'mailbox' }, done = { have = { item = 32, count = 20, mail = 'auction' } } }
""")
    want("the mail's steps added", lua.eval("CARRY ~= nil and HAUL ~= nil"), True)
    lua.execute("BAGS[30], BAGS[32] = 1, 12 SCRIPTS.OnEvent(nil, 'BAG_UPDATE_DELAYED')")
    want("part of the mail taken: neither done", lua.eval("WC.Errands.Get(CARRY).doneAt == nil and WC.Errands.Get(HAUL).doneAt == nil"), True)
    told("the rest of the mail taken", "BAGS[31], BAGS[32] = 1, 20 SCRIPTS.OnEvent(nil, 'BAG_UPDATE_DELAYED')")
    want("all of the mail taken, by no press of ours: both done",
         lua.eval("WC.Errands.Get(CARRY).doneAt ~= nil and WC.Errands.Get(HAUL).doneAt ~= nil"), True)

    # Presses use the saved terms and current progress. Only mailbox and house receipts complete orders.
    lua.execute("""
        local E, m = WC.Errands, WC.Mail
        local pick, finish, taken, sent
        WC.Pressing = function() return true end
        m.CanCollect, m.CanCompose = function() return true end, function() return true end
        m.House = function() end
        m.Collect = function(p, cb, items) pick, finish, taken = p, cb, items end
        BAGS[30], BAGS[31] = 1, 0
        local id = assert(E.Add{ text='Take kit', done={have={items={30,31},mail='items'}} })
        E.State(E.Get(id)).press.fn()
        assert(taken and not pick(nil,nil) and not pick(nil,{id=30}) and pick(nil,{id=31}) and not pick(nil,{id=32}))
        local by = assert(E.Add{ text='Check invoices', done={collected={source='auction'}} })
        E.State(E.Get(by)).press.fn()
        assert(pick == m.House and not E.Get(by).doneAt)
        finish("Bags full")
        assert(not E.Get(by).doneAt)
        E.State(E.Get(by)).press.fn()
        finish()
        assert(E.Get(by).doneAt)
        m.Compose = function(...) sent = {...} end
        id = assert(E.Add{ text='Send kit', done={sent={to='Mail Alt',items={[31]=9},money=20,keep={[31]=1}}} })
        HEARS.MAIL_SENT({to='Mail Alt',items={[31]=4},money=3})
        local order = E.Get(id)
        E.State(order).press.fn()
        assert(sent[1]=='Mail Alt' and sent[2][31]==5 and sent[3]==17 and sent[4][31]==1 and sent[5]==id)
        assert(not order.doneAt, 'preparing the mail completed the order')
        local first = assert(E.Add{ text='Also send kit', done={sent={to='Mail Alt',items={[31]=5},money=17}} })
        HEARS.MAIL_SENT({to='Mail Alt',items={[31]=5},money=17,by=id})
        assert(order.doneAt and not E.Get(first).doneAt)
        local press = E.State(E.Get(first)).press
        sent = nil
        E.Remove(first)
        press.fn()
        assert(not sent, 'a removed errand prepared a draft')
    """)

    rules = "".join(open(p, encoding="utf-8").read() for p in glob.glob(os.path.join(ROOT, "agent", "*.md")))
    for kind in CASES:
        if not re.search(rf'"{kind}"\s*:', rules):
            fails.append(f"agent/*.md never names JSON key {kind}")

    with open(os.path.join(ROOT, "docs", "proposals", "ah-trading.md"), encoding="utf-8") as source:
        design = source.read().split("## The design", 1)[1]
    retired = re.findall(r"\bWCAH(?:Buy(?:Each)?|Cancel|Post)\b", design + rules)
    if retired:
        fails.append("retired auction presses in the trading instructions: " + ", ".join(sorted(set(retired))))

    for f in fails:
        print("FAIL", f)
    print(f"errand kinds: {len(CASES)} kinds, {len(fails)} failed")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
