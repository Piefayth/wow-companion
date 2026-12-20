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
local function add(done)
 return WC.Errands.Add{ text=done, done=assert(loadstring("return "..done))() }
end
local _,why=add("{}")
local listed={}
for kind in why:match("%((.*)%)$"):gmatch("%w+") do assert(not listed[kind]) listed[kind]=true end
for _,case in ipairs({
 {"have","{ item = 'x' }","{ item = 25, count = 2 }"},
 {"collected","{ source = 'all' }","{ source = 'auction' }"},
 {"bid","{ auction = 60, item = 25, amount = 1.5 }","{ auction = 60, item = 25, amount = 99 }"},
 {"bought","{ item = 25 }","{ items = { 25, 26 }, limit = 90 }"},
 {"posted","{ item = 25, count = 3 }","{ item = 25, count = 3, each = 97, length = 2 }"},
 {"visit","{ npc = 3, kind = 'mailbox' }","{ npc = 3, kind = 'merchant' }"},
 {"reach","{ map = 1, x = 500, y = 2 }","{ map = 1, x = 50, y = 50, r = 10 }"},
 {"quest","{ id = 7, state = 'begun' }","{ id = 7 }"},
 {"level","1","20"},
 {"skill","{ name = 'Juggling', rank = 1 }","{ name = 'Skinning', rank = 100 }"},
 {"known","{ spell = 999999 }","{ spell = 133 }"},
 {"scanned","{ house = 1 }","{ house = 'Horde' }"},
 {"sent","{ to = 'Bank Alt' }","{ to = 'Bank Alt', items = { [25] = 20 } }"},
 {"currency","{ id = 9999, count = 1 }","{ id = 3402, count = 5 }"},
 {"cancelled","{ item = 25 }","{ item = 25, auctions = { 701, 702 } }"},
}) do
 local kind,wrong,right=unpack(case)
 assert(listed[kind],kind)
 listed[kind]=nil
 local _,why=add("{ "..kind.." = "..wrong.." }")
 assert(why and starts(why,kind),why)
 assert(add("{ "..kind.." = "..right.." }"))
end
assert(not next(listed))
for _,ev in ipairs({"PLAYER_LOGIN","BAG_UPDATE_DELAYED","QUEST_LOG_UPDATE","PLAYER_LEVEL_UP","SKILL_LINES_CHANGED","MERCHANT_SHOW","BANKFRAME_OPENED","ZONE_CHANGED","ZONE_CHANGED_NEW_AREA"}) do assert(EVENTS[ev],ev) end
assert(EVENTS.TICK==nil)
for _,name in ipairs({"Cooking","First Aid","Fishing"}) do want(name,WC.Errands.SkillRank(name),50) end
local function pending(kind)
 for _,e in pairs(WC.Errands.List()) do if e.text:match("{ (%w+)")==kind then return true end end
 return false
end
local function told(label,fn)
 local n=SENT.ERRANDS_CHANGED or 0
 fn()
 assert((SENT.ERRANDS_CHANGED or 0)>n,label)
end
local function exported()
 local out={}
 EXPORT(function(l) out[#out+1]=l end)
 return table.concat(out,"\n")
end
do
local guid, secret = UnitGUID, {}
        issecretvalue = function(v) return v == secret end
        UnitGUID = function() return secret end
        SCRIPTS.OnEvent(nil, "MERCHANT_SHOW")
        UnitGUID = guid
end
want("a secret GUID leaves the visit open", pending("visit"), true)
NPC = 4 SCRIPTS.OnEvent(nil, 'MERCHANT_SHOW')
want("a visit to another NPC", pending("visit"), true)
NPC = 3 SCRIPTS.OnEvent(nil, 'MERCHANT_SHOW')
want("a visit to its NPC", pending("visit"), false)
HERE = { 1, 52, 50 } SCRIPTS.OnUpdate(nil, 2.5)
want("a point reached", pending("reach"), false)
LEVEL = 20 SCRIPTS.OnEvent(nil, 'PLAYER_LEVEL_UP')
want("a level reached", pending("level"), false)
told("an errand added", function() WC.Errands.Add{ text = 'told', done = { level = 30 } } end)
told("an errand edited", function() WC.Errands.Edit('told', { text = 'told again' }) end)
told("an errand removed", function() WC.Errands.Remove('told again') end)
local soon = assert(E.Add{ text = 'done soon', done = { level = 30 } })
local membership = E.All()
told("progress before completion", function() LEVEL = 29 SCRIPTS.OnEvent(nil, 'PLAYER_LEVEL_UP') end)
assert(E.State(E.Get(soon)).count == '29/30' and not E.Get(soon).doneAt)
told("an errand done", function() LEVEL = 30 SCRIPTS.OnEvent(nil, 'PLAYER_LEVEL_UP') end)
assert(E.All() == membership and E.Get(soon).doneAt)
for _, m in ipairs(MODULES) do if m.Enable then m:Enable() end end
do
MEAT = WC.Errands.Add{ text = 'Buy 200 Big Bear Meat', done = { bought = { item = 3730, count = 200, limit = 149, house = 'Horde' } } }
OTHER = WC.Errands.Add{ text = 'Buy 200 more', done = { bought = { item = 3730, count = 200 } } }
end
do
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
end
for _,done in ipairs({{bought={item=3730,count=5}},{posted={item=25,count=3,each=97,length=2}},{cancelled={item=25,auctions={990}}}}) do
 local _,why=WC.Errands.Add{text='pressed',done=done,press={label='Do',macro='/run DoIt()'}}
 want("custom press refused",why,"an errand makes its own press; give its terms")
end
do
SAID = {}
local say = WC.Say
WC.Say = function(text) SAID[#SAID + 1] = text end
local buy = E.Insert{ everyone = true, added = 0, text = 'Old buy', done = { bought = { item = 3730, count = 5, got = 0 } },
	press = { label = 'Buy', macro = '/run old_buy()' } }
local post = E.Insert{ everyone = true, added = 0, text = 'Old post', done = { posted = { item = 25, count = 3, got = 0 } } }
local collect = E.Insert{ everyone = true, added = 0, text = 'Old collect', done = { have = { item = 25, count = 9 } },
	press = { label = 'Collect', macro = '/run old_collect()' } }
WC.Mail = { Open = function() return true end }
local send = assert(E.Add{ text = 'Send the old buy', needs = buy.id, done = { sent = { to = 'Bank Alt', money = 1 } },
    place = { nearest = 'mailbox' } })
assert(E.State(E.Get(send)).need == 'Wait')
SCRIPTS.OnEvent(nil, 'PLAYER_LOGIN')
local state = E.State(E.Get(send))
assert(state.need == 'Wait' and not state.press and state.words == 'Missing errand ' .. buy.id, 'missing buy released its send')
want("old macro errands dropped", E.Get(buy.id) == nil and E.Get(post.id) == nil and E.Get(collect.id) == nil, true)
WC.Say = say
end
table.sort(SAID)
want("drops",SAID,{"Errand dropped, its terms were a macro's (add it again): Old buy","Errand dropped, its terms were a macro's (add it again): Old collect","Errand dropped, its terms were a macro's (add it again): Old post"})
WC.Errands.Pressing(WC.Errands.Get(MEAT))
HEARS.AH_BOUGHT(3730, 1, MEAT, 'Neutral')
want("a purchase at another house cannot fill the order", WC.Errands.Get(MEAT).done.bought.got, 0)
told("a step's press failed", function() HEARS.AH_PRESS_FAILED(MEAT, '200 quoted at 1s77c each, limit 1s49c') end)
want("the failure kept on the errand", WC.Errands.Get(MEAT).failed and WC.Errands.Get(MEAT).failed.why, "200 quoted at 1s77c each, limit 1s49c")
want("the failed errand still in E.List()", (function() for _, e in ipairs(WC.Errands.List()) do if e.id == MEAT then return true end end return false end)(), true)

assert(exported():match("Buy 200 Big Bear Meat[^\n]*FAILED %d%d:%d%d: 200 quoted at 1s77c each, limit 1s49c"))
HEARS.AH_PRESS_FAILED(nil, 'a press no errand made')
want("a press no errand made fails no errand", WC.Errands.Get(OTHER).failed, nil)
told("a failed step pressed again", function() WC.Errands.Pressing(WC.Errands.Get(MEAT)) end)
want("pressed again, its failure goes", WC.Errands.Get(MEAT).failed, nil)
HEARS.AH_PRESS_FAILED(MEAT, 'not 200 listed')
HEARS.AH_BOUGHT(3730, 200, MEAT, 'Horde')
want("bought counts toward the errand that pressed", WC.Errands.Get(MEAT).doneAt ~= nil, true)
want("its failure goes when it is done", WC.Errands.Get(MEAT).failed, nil)
want("the unrestricted order receives only the neutral purchase", WC.Errands.Get(OTHER).done.bought.got, 1)
do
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
end
seller=post()

do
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
end
MAILED = WC.Errands.Add{ text = 'Mail leather to the bank', done = { sent = { to = 'Mule Alt', items = { [25] = 20 }, money = 100 } }, place = { nearest = 'mailbox' } }
HEARS.MAIL_SENT({ to = 'mule alt', items = { [25] = 12 }, money = 100 })
want("a part sent: not done", WC.Errands.Get(MAILED).doneAt, nil)
HEARS.MAIL_SENT({ to = 'Someone Else', items = { [25] = 8 }, money = 0 })
want("a send to another name counts nothing", WC.Errands.Get(MAILED).doneAt, nil)
HEARS.MAIL_SENT({ to = 'Mule Alt', items = { [25] = 8 }, money = 0 })
want("all of it sent: done", WC.Errands.Get(MAILED).doneAt ~= nil, true)
ONE = WC.Errands.Add{ text = 'a', done = { sent = { to = 'Pack Alt', items = { [25] = 5 } } } } TWO = WC.Errands.Add{ text = 'b', done = { sent = { to = 'Pack Alt', items = { [25] = 5 } } } } HEARS.MAIL_SENT({ to = 'Pack Alt', items = { [25] = 5 }, money = 0 })
want("one send of 5 does one errand of 5, not both", (WC.Errands.Get(ONE).doneAt ~= nil) ~= (WC.Errands.Get(TWO).doneAt ~= nil), true)
_, why = add("{ cancelled = { item = 25, auctions = { 800 } } }")
want("a listing the record has cancelled: already done", why, "already done now: it would vanish at once")
_, why = add("{ cancelled = { item = 25, auctions = { 803, 804 } } }")
want("listings the record has expired and unlisted: already done", why, "already done now: it would vanish at once")
_, why = add("{ cancelled = { item = 25, auctions = { 900 } } }")
want("a listing of another item refused", why, "cancelled: auction 900 is a listing of item 26")
TAKE = WC.Errands.Add{ text = 'Take down the leather', done = { cancelled = { item = 25, auctions = { 800, 801, 802, 805 } } } }
want("its progress: the record's cancel had", (function() local p = WC.Errands.Progress(WC.Errands.Get(TAKE)) return p.kind .. ' ' .. p.got .. '/' .. p.of .. ' ' .. p.item end)(), "cancelled 1/4 25")
HEARS.AH_GONE(801, 25, 'cancelled', nil) HEARS.AH_GONE(999, 25, 'cancelled', TAKE)

assert(contains(exported(),"Take down the leather  [done: cancelled 2/4]"))
HEARS.AH_PRESS_FAILED(TAKE, 'refused by the house (error 7)')
want("a cancel's failure kept on its errand", WC.Errands.Get(TAKE).failed.why, "refused by the house (error 7)")
HEARS.AH_GONE(805, 25, 'unlisted')
want("a listing sold out (unlisted) had, one still up", WC.Errands.Progress(WC.Errands.Get(TAKE)).got, 3)
told("the last listing expired", function() HEARS.AH_GONE(802, 25, 'expired') end)
want("every listing off the house: done, its failure gone", WC.Errands.Get(TAKE).doneAt ~= nil and WC.Errands.Get(TAKE).failed == nil, true)
do
BAGS = {}
C_Item.GetItemCount = function(id) return BAGS[id] or 0 end
CARRY = WC.Errands.Add{ text = 'Carry the kit', place = { nearest = 'mailbox' }, done = { have = { items = { 30, 31 }, mail = 'items' } } }
HAUL = WC.Errands.Add{ text = 'Collect the leather', place = { nearest = 'mailbox' }, done = { have = { item = 32, count = 20, mail = 'auction' } } }
end
want("the mail's steps added", CARRY ~= nil and HAUL ~= nil, true)
BAGS[30], BAGS[32] = 1, 12 SCRIPTS.OnEvent(nil, 'BAG_UPDATE_DELAYED')
want("part of the mail taken: neither done", WC.Errands.Get(CARRY).doneAt == nil and WC.Errands.Get(HAUL).doneAt == nil, true)
told("the rest of the mail taken", function() BAGS[31], BAGS[32] = 1, 20 SCRIPTS.OnEvent(nil, 'BAG_UPDATE_DELAYED') end)
want("all of the mail taken, by no press of ours: both done", WC.Errands.Get(CARRY).doneAt ~= nil and WC.Errands.Get(HAUL).doneAt ~= nil, true)
do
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
end
