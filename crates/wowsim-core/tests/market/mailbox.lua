assert(o.heard)
local calls, out = TAKECALLS
FILL() INBOX[#INBOX + 1] = { sender = 'Prankster', subject = 'Auction won: Free Gold', money = 0, items = {} } INBOX[#INBOX + 1] = { sender = 'House', system = true, subject = 'Auction canceled: Tangy', money = 0, items = { [1] = { id = 5504, n = 5 } } } READ_INBOX = WC.Mail.Inbox()
want("the player's letters stay unread through an inbox read", (function() local t = {} for _, m in ipairs(INBOX) do if not m.system then t[#t + 1] = tostring(m.read == true) end end return table.concat(t, ',') end)(), "false,false,false,false")
want("a player's letter titled as the house's is not the house's", READ_INBOX[6].house, false)
want("a player's letter titled as the house's is not the house's", READ_INBOX[6].invoice, nil)
want("the house's invoices opened, read", INBOX[1].read, true)
want("the house's invoices opened, read", READ_INBOX[1].invoice, "seller")
want("the invoice's facts kept in Blizzard's order", (function() local m = READ_INBOX[1] return ('%s %s %s %s %s:%s'):format(m.other, m.bid, m.deposit, m.cut, m.etaHour, m.etaMin) end)(), "Buyer Bo 1000 20 50 14:5")
want("a canceled return known as canceled", READ_INBOX[7].houseKind, "canceled")
want("a canceled return known as canceled", READ_INBOX[7].returned, true)
want("a return known by its subject, never opened", READ_INBOX[7].returned, true)
want("a return known by its subject, never opened", INBOX[7].read == true, false)
FILL() SAID = {} WC.Mail.Collect()
want("a collect with the mailbox shut", SAID[1], "Mail: Not here.")
FILL() FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo) WC.Mail.Collect()
TICK(1)
want("the first take: the first mail's money", calls(), "money Auction successful: Dew")
want("nothing noted before it lands", COLLECTED(), "")
PENDING_HELD = PENDING PENDING = function() end
local p = PENDING_HELD PENDING = function() PENDING = p end TICK(1)
want("nothing asked while a command is out", calls(), "")
SETTLE()
want("every money and attachment but a COD's and a GM's, in the inbox's order", calls(), "item Auction won: Tangy:5504 | money stuff | item stuff:9 | item stuff:10")
want("the house's noted as each landed, the alt's not", COLLECTED(), "seller Dew x5 950 | buyer 5504 x20 nil")
want("the COD and the GM's mail are left", #INBOX, 2)
want("the collect ended", WC.Mail.Taking() == nil, true)
want("and said what it took, and what it left and why", SAID[#SAID], "Mail: took 5. COD: 1 left to pay. From a GM: 1 to open.")
FILL() table.insert(INBOX, {sender='Alt', subject='stuff', money=100, items={}}) WC.Mail.CollectLetter(WC.Mail.Inbox()[5]) SETTLE()
want("one letter only", calls(), "money stuff | item stuff:9 | item stuff:10")
want("following letter still there", #INBOX, 5)
NO_CLOSE_EVENT = true WowCompanionMarketDB.trades = {} INBOX = { { sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, { sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, { sender = 'House', system = true, subject = 'Auction successful: Dew', money = 950, invoice = { kind = 'seller', name = 'Dew', count = 5 } }, } SAID = {} WC.Mail.Collect() SETTLE() NO_CLOSE_EVENT = false
want("no close, no further commands or receipt", calls(), "item Auction won: Tangy:5504")
want("no close, no further commands or receipt", #INBOX, 2)
want("no close, no further commands or receipt", COLLECTED(), "")
assert(not WC.Mail.CanCollect()); FIRE('CLOSE_INBOX_ITEM', 1); FIRE('MAIL_INBOX_UPDATE')
want("late confirmation settles exactly one take", COLLECTED(), "buyer 5504 x20 nil")
WC.Mail.Collect(); SETTLE()
want("remaining identical letter and money", calls(), "item Auction won: Tangy:5504 | money Auction successful: Dew")
want("remaining identical letter and money", #INBOX, 0)
want("remaining identical letter and money", COLLECTED(), "buyer 5504 x20 nil | buyer 5504 x20 nil | seller Dew x5 950")
LATE_CLOSE = true WowCompanionMarketDB.trades = {} INBOX = { { sender = 'House', system = true, subject = 'Auction successful: Murloc Eye', money = 900, invoice = { kind = 'seller', name = 'Murloc Eye', count = 6 } }, { sender = 'House', system = true, subject = 'Auction successful: Murloc Eye', money = 900, invoice = { kind = 'seller', name = 'Murloc Eye', count = 6 } }, { sender = 'House', system = true, subject = 'Auction successful: Murloc Eye', money = 2400, invoice = { kind = 'seller', name = 'Murloc Eye', count = 16 } }, { sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, { sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, } SAID = {} WC.Mail.Collect() SETTLE() LATE_CLOSE = false
want("Take all with each close late: every sale and every item taken", #INBOX, 0)
want("Take all with each close late: every sale and every item taken", SAID[#SAID], "Mail: took 5.")
want("Take all with each close late: each noted once", COLLECTED(), "seller Murloc Eye x6 900 | seller Murloc Eye x6 900 | seller Murloc Eye x16 2400 | buyer 5504 x20 nil | buyer 5504 x20 nil")
calls()
NO_CLOSE_EVENT = true INBOX = { { sender = 'Alt', subject = 'stuff', money = 100, items = {} }, { sender = 'Alt', subject = 'stuff', money = 100, items = {} }, } WC.Mail.CollectLetter(WC.Mail.Inbox()[1]) SETTLE() NO_CLOSE_EVENT = false
want("CollectLetter without CLOSE_INBOX_ITEM takes one letter only", calls(), "money stuff")
want("CollectLetter without CLOSE_INBOX_ITEM takes one letter only", #INBOX, 1)
assert(not WC.Mail.CanCollect()); FIRE('CLOSE_INBOX_ITEM', 1); FIRE('MAIL_INBOX_UPDATE')
FILL() WowCompanionMarketDB.trades = { ['Tester Realm'] = { { ev = 'bought', id = 9, units = 3, at = 0 } } } FAILS[9] = true WC.Mail.Collect() SETTLE()
out = calls()
want("a failed attachment asked once", (select(2,out:gsub("item stuff:9",""))), 1)
want("the rest still taken", contains(out,"item stuff:10"), true)
want("the failed one not noted", contains(COLLECTED(),"9 x3"), false)
FILL() WowCompanionMarketDB.trades = {} SILENT[5504] = true WC.Mail.Collect() SETTLE()
out = calls()
want("a silent refusal asked once, the collect ends", (select(2,out:gsub("Auction won: Tangy:5504",""))), 1)
want("a silent refusal asked once, the collect ends", WC.Mail.Taking() == nil, true)
want("a silent refusal not noted", contains(COLLECTED(),"5504"), false)
assert(not WC.Mail.CanCollect()); FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')
FILL() WowCompanionMarketDB.trades = {} local m = WC.Mail.Inbox()[4] WC.Mail.Take(m, m.items[1]) INBOX[#INBOX + 1] = { sender = 'House', subject = 'Auction won: Tangy', money = 5, invoice = { kind = 'buyer' }, items = { [1] = { id = 5504, n = 20 } }, system = true } SETTLE()
want("mail shown mid-take leaves the take landed", contains(COLLECTED(),"buyer 5504 x20"), true)
calls()
do
FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        local doneRes
        WC.Mail.Take(m, m.items[1], function(_, res) doneRes = res end)
        local pending = C_Mail.IsCommandPending
        C_Mail.IsCommandPending = function() return true end
        PENDING = nil
        UNTIL(function() return doneRes ~= nil end, 100, "interrupted take")
        assert(doneRes and doneRes.status == "interrupted" and not WC.Mail.CanCollect())
        -- While the server command is still pending, an inbox update must not clear interrupted prematurely
        FIRE("MAIL_INBOX_UPDATE")
        assert(not WC.Mail.CanCollect() and COLLECTED() == "")
        -- Once no command is pending and the inbox confirms the item did not land, clear the deadlock without recording a collection
        C_Mail.IsCommandPending = pending
        FIRE("MAIL_INBOX_UPDATE")
        assert(WC.Mail.CanCollect() and COLLECTED() == "")

        -- Ghost envelope race (measured live on Penny 2026-12-14): CLOSE_INBOX_ITEM fires while the
        -- emptied envelope still occupies slot 1 (n=2/2, money=0, attached=nil) and only vanishes on
        -- a later MAIL_INBOX_UPDATE (n=1/1). Mail.lua must wait for the ghost removal before taking
        -- the multi-attachment mail behind it so that mail is taken at index 1 without hanging on
        -- "Awaiting inbox confirmation."
        WowCompanionMarketDB.trades = {}
        INBOX = {
            { sender = 'Horde Auction House', system = true, subject = 'Auction won: Big Bear Meat (190)', money = 0,
              invoice = { kind = 'buyer', name = 'Big Bear Meat', count = 20 }, items = { [1] = { id = 3730, n = 20 } } },
            { sender = 'Horde Auction House', system = true, subject = 'Auction won: Big Bear Meat (320)', money = 0,
              invoice = { kind = 'buyer', name = 'Big Bear Meat', count = 40 },
              items = { [1] = { id = 3730, n = 20 }, [2] = { id = 3730, n = 20 } } },
        }
        local origTakeItem = TakeInboxItem
        local ghostMail
        TakeInboxItem = function(i, slot)
            local m = INBOX[i]
            local it = m.items[slot]
            PENDING = function()
                m.items[slot] = nil
                if m.money == 0 and not next(m.items) then
                    -- Real WoW 1.60.1 sequence: CLOSE_INBOX_ITEM + MAIL_INBOX_UPDATE while ghost still sits at i
                    ghostMail = m
                    FIRE("CLOSE_INBOX_ITEM", i)
                    FIRE("MAIL_INBOX_UPDATE")
                else
                    FIRE("MAIL_INBOX_UPDATE")
                end
            end
        end
        SAID = {}
        local batchRes
        WC.Mail.Collect(nil, function(_, res) batchRes = res end)
        TICK(2) -- mail 1 empties, ghost still at index 1 (n=2/2); collector waits rather than taking index 2!
        assert(#INBOX == 2 and WC.Mail.Taking() and WC.Mail.Taking().took == 0,
            "collector must wait for ghost envelope removal before taking next mail")
        -- 100ms later WoW removes the ghost envelope and fires MAIL_INBOX_UPDATE (n=1/1)
        table.remove(INBOX, 1)
        ghostMail = nil
        FIRE("MAIL_INBOX_UPDATE")
        UNTIL(function() return #INBOX == 1 and not next(INBOX[1].items) and not PENDING end, 100, "mail 2 slots")
        assert(#INBOX == 1 and not next(INBOX[1].items), "mail 2 slots must finish while ghost 2 waits")
        table.remove(INBOX, 1)
        FIRE("MAIL_INBOX_UPDATE")
        SETTLE()
        TakeInboxItem = origTakeItem
        assert(#INBOX == 0 and WC.Mail.CanCollect() and batchRes and batchRes.status == "collected",
            "ghost envelope batch must collect cleanly without Awaiting inbox confirmation: " .. tostring(SAID[#SAID]))
        assert(COLLECTED() == "buyer 3730 x20 nil | buyer 3730 x20 nil | buyer 3730 x20 nil",
            "each attachment must be noted once: " .. tostring(COLLECTED()))

        -- Interrupted state must still clear on MAIL_INBOX_UPDATE even when inbox is 0/N (overflow loading)
        -- and when IsCommandPending clears after MAIL_INBOX_UPDATE already arrived.
        FILL() WowCompanionMarketDB.trades = {}
        local m2 = WC.Mail.Inbox()[4]
        local doneRes2
        WC.Mail.Take(m2, m2.items[1], function(_, res) doneRes2 = res end)
        C_Mail.IsCommandPending = function() return true end
        PENDING = nil
        UNTIL(function() return doneRes2 ~= nil end, 100, "interrupted take 2")
        assert(doneRes2 and doneRes2.status == "interrupted" and not WC.Mail.CanCollect())
        local origNum = GetInboxNumItems
        GetInboxNumItems = function() return 0, 12 end -- loading() == true so keepReading() returns early!
        FIRE("MAIL_INBOX_UPDATE")
        assert(not WC.Mail.CanCollect(), "still pending command must keep interrupted")
        C_Mail.IsCommandPending = pending
        TICK(1) -- commands:OnUpdate clears interrupted automatically without needing another MAIL_INBOX_UPDATE
        GetInboxNumItems = origNum
        assert(WC.Mail.CanCollect() and COLLECTED() == "",
            "commands:OnUpdate must clear interrupted once pending command ends after MAIL_INBOX_UPDATE")
end
calls()
FILL() WowCompanionMarketDB.trades = {} local m = WC.Mail.Inbox()[4] WC.Mail.Take(m, m.items[1]) FIRE('MAIL_FAILED', 999) SETTLE()
want("a failure naming another item leaves this take landed", contains(COLLECTED(),"buyer 5504 x20"), true)
calls()
do
FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        WC.Mail.Take(m, m.items[1])
        assert(C_Mail.IsCommandPending())
        FIRE('MAIL_FAILED', 5504)
        PENDING = nil
        SETTLE()
end
want("matching-item MAIL_FAILED while pending: not noted", COLLECTED(), "")
calls()
do
FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        WC.Mail.Take(m, m.items[1])
        PENDING = nil
        table.remove(INBOX, 1)
        FIRE('CLOSE_INBOX_ITEM', 1)
        table.remove(INBOX, 4)
        FIRE('CLOSE_INBOX_ITEM', 4)
        SETTLE()
end
want("an earlier close: the mail at the take's old place closing is not its receipt", COLLECTED(), "")
FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')
calls()
do
FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        WC.Mail.Take(m, m.items[1])
        PENDING = nil
        table.remove(INBOX, 1)
        FIRE('CLOSE_INBOX_ITEM', 1)
        table.remove(INBOX, 3)
        FIRE('CLOSE_INBOX_ITEM', 3)
        SETTLE()
end
want("an earlier close: the take's mail closing at its new place is its receipt", COLLECTED(), "buyer 5504 x20 nil")
calls()
FILL() WowCompanionMarketDB.trades = { ['Tester Realm'] = { { ev = 'bought', id = 9, units = 3, at = 0 } } } WC.Mail.Collect() SETTLE()
want("unrelated attachment left out of the record", contains(COLLECTED(),"9 x3"), false)
FILL() WowCompanionMarketDB.trades = {} WC.Mail.Collect(nil, nil, 42) SETTLE()
want("explicit errand pickup", contains(COLLECTED(),"taken 9 x3 nil"), true)
do
WowCompanionMarketDB.trades = { ['Tester Realm'] = { { ev = 'posted', auction = 77, id = 17056, units = 200, each = 649, at = 0 } } }
        MARKET_OPEN = "Horde"
        UnitGUID = function() return "Player-1" end
        C_AuctionHouse.IsThrottledMessageSystemReady = function() return true end
        for _, f in ipairs(FRAMES) do
            if f.events.AUCTION_HOUSE_SHOW then f.scripts.OnEvent(f, "AUCTION_HOUSE_SHOW") end
        end
        OWNED = {}
        C_AuctionHouse.GetNumOwnedAuctions = function() return #OWNED end
        C_AuctionHouse.HasFullOwnedAuctionResults = function() return true end
        C_AuctionHouse.GetOwnedAuctionInfo = function(i) return OWNED[i] end
        function OWNED_READ(rows)
            OWNED = {}
            for _, r in ipairs(rows) do
                OWNED[#OWNED + 1] = { auctionID = r[1], itemKey = { itemID = r[2] }, quantity = r[3], buyoutAmount = r[4], status = r[5] }
            end
            for _, f in ipairs(FRAMES) do
                if f.events.OWNED_AUCTIONS_UPDATED and f.events.AUCTION_HOUSE_SHOW then f.scripts.OnEvent(f, 'OWNED_AUCTIONS_UPDATED') end
            end
        end
        function SOLD()
            local out = {}
            for _, t in ipairs(WC.Trade.Record()) do
                if t.ev == 'sold' then out[#out + 1] = ('%d:%d:%d'):format(t.auction, t.units, t.total) end
            end
            return table.concat(out, ' ')
        end
end
OWNED_READ({ { 77, 17056, 127, 649, 0 }, { 77, 17056, 73, 47377, 1 } })
want("a part sold: its units and its price", SOLD(), "77:73:47377")
OWNED_READ({ { 77, 17056, 127, 649, 0 }, { 77, 17056, 73, 47377, 1 } })
want("the same list again: nothing more", SOLD(), "77:73:47377")
OWNED_READ({ { 77, 17056, 60, 649, 0 }, { 77, 17056, 40, 25960, 1 } })
want("a smaller listing proves no additional sale", SOLD(), "77:73:47377")
assert(WC.Trade.Gone(77) == nil)
OWNED_READ({ { 78, 2589, 5, 500, 1 } }) OWNED_READ({ { 78, 2589, 8, 800, 1 } })
want("no post: the sold rows' units", SOLD(), "77:73:47377 78:5:500 78:3:300")
assert(WC.Trade.Gone(77) == "unlisted" and WC.Trade.Gone(78) == nil)
WC.Trade.Note('cancelled', { auction = 77, id = 17056, units = 50, total = 32450, cost = 0 }) OWNED_READ({ { 77, 17056, 30, 19470, 1 } })
want("cancelled: no sale inferred from what came back", SOLD(), "77:73:47377 78:5:500 78:3:300")
assert(WC.Trade.Gone(77) == "cancelled")
OWNED_READ({{79,2589,3,101,1}}) OWNED_READ({{79,2589,4,136,1}})
assert(SOLD():match("79:3:101 79:1:35$"))
FILL() WowCompanionMarketDB.trades = {} INBOX[1].unloaded = true SAID = {} WC.Mail.Collect() SETTLE()
want("an unread invoice: its money not taken", contains(calls(),"money Auction successful: Dew"), false)
want("an unread invoice: its money not taken", COLLECTED(), "buyer 5504 x20 nil")
want("an unread invoice: said", SAID[#SAID], "Mail: took 4. COD: 1 left to pay. From a GM: 1 to open. Not collected: 1 invoice still loading.")
want("an unread invoice: no take of it", select(2, WC.Mail.Take(WC.Mail.Inbox()[1])), "Loading")
INBOX[1].unloaded = nil WC.Mail.Collect() SETTLE()
want("the invoice read: taken and noted", calls(), "money Auction successful: Dew")
want("the invoice read: taken and noted", COLLECTED(), "buyer 5504 x20 nil | seller Dew x5 950")
FILL() FREE = 0 SAID = {} WC.Mail.Collect() SETTLE()
want("full bags: all free money", calls(), "money Auction successful: Dew | money stuff")
want("full bags: what stayed", SAID[#SAID], "Mail: took 2. Bags full: 3 attachments left. COD: 1 left to pay. From a GM: 1 to open.")
for _,reverse in ipairs({false,true}) do
do
FILL(); FREE=0
          INBOX={{sender='Alt',subject='item',money=0,items={{id=9,n=1}}},
                 {sender='Alt',subject='coins',money=100,items={}}, INBOX[2], INBOX[3],
                 {sender='Alt',subject='letter',money=0,items={}}}
          if reverse then INBOX[1],INBOX[2]=INBOX[2],INBOX[1] end
          WC.Mail.Collect(); SETTLE()
          assert(not WC.Mail.Taking() and not PENDING and MONEY==1100 and #INBOX==4)
          assert(INBOX[1].items[1].id==9 and INBOX[2].cod==500 and INBOX[3].gm and not INBOX[4].read)
end
want("both orders, only the free money", calls(), "money coins")
want("partial completion", SAID[#SAID], "Mail: took 1. Bags full: 1 attachment left. COD: 1 left to pay. From a GM: 1 to open.")
WC.Mail.Collect(); SETTLE()
want("blocked-only job finished without a take", calls(), "")
want("blocked-only job finished without a take", WC.Mail.Taking() == nil, true)
want("blocked-only completion", SAID[#SAID], "Mail: took 0. Bags full: 1 attachment left. COD: 1 left to pay. From a GM: 1 to open.")
end
FILL(); FREE=1; INBOX={INBOX[4], INBOX[5], INBOX[1]}; WC.Mail.Collect(); TICK(); FREE=0; SETTLE()
want("bag filled mid-job", calls(), "item Auction won: Tangy:5504 | money stuff | money Auction successful: Dew")
FILL(); FREE=0; WC.Mail.Collect(WC.Mail.House); SETTLE()
want("house filter not widened", calls(), "money Auction successful: Dew")
FILL(); FREE=0; WC.Mail.CollectLetter(WC.Mail.Inbox()[5]); SETTLE()
want("letter filter not widened", calls(), "money stuff")
FILL(); WC.Mail.CollectLetter(WC.Mail.Inbox()[5]); table.insert(INBOX,5,{sender='Alt',subject='stuff',money=100,items={{id=999,n=1}}}); FIRE('MAIL_INBOX_UPDATE'); SETTLE()
want("new envelope before dispatch", calls(), "")
FILL(); WC.Mail.CollectLetter(WC.Mail.Inbox()[5]); TICK(); table.insert(INBOX,5,{sender='Alt',subject='stuff',money=0,items={{id=777,n=1}}}); FIRE('MAIL_INBOX_UPDATE'); SETTLE()
want("new envelope while awaiting reply", calls(), "money stuff")
FIRE('MAIL_FAILED'); FIRE('MAIL_INBOX_UPDATE')
FILL(); WC.Mail.Collect(); TICK(); FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo)
want("first take before closing", calls(), "money Auction successful: Dew")
FILL(); FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo); SETTLE()
want("close and reopen between frames: no old job", calls(), "")
want("close and reopen between frames: no old job", WC.Mail.Taking() == nil, true)
FIRE('MAIL_FAILED'); FIRE('MAIL_INBOX_UPDATE')
FILL(); WowCompanionMarketDB.trades={}; SILENT[5504]=true; local m=WC.Mail.Inbox()[4]; WC.Mail.CollectLetter(m); TICK(); table.remove(INBOX,1); FIRE('CLOSE_INBOX_ITEM',1); SETTLE()
want("unrelated close", calls(), "item Auction won: Tangy:5504")
want("unrelated close", COLLECTED(), "")
FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')
do
FILL(); FREE=0; INBOX={INBOX[4]}; local count, check, allowed=GetInboxNumItems,CheckInbox,C_Mail.CanCheckInbox
        local hidden, release, checks=1,NOW+1,0
        GetInboxNumItems=function() return #INBOX,#INBOX+hidden end
        C_Mail.CanCheckInbox=function() return NOW>=release,math.max(0,release-NOW) end
        CheckInbox=function() checks=checks+1; release=NOW+15 end
        WC.Mail.Collect(); UNTIL(function() return checks == 1 end, 60, "overflow check"); assert(checks==1 and WC.Mail.Taking())
        INBOX[2]={sender='Alt',subject='page two',money=100,items={}}; hidden=0; FIRE('MAIL_INBOX_UPDATE'); SETTLE()
        assert(checks==1 and not WC.Mail.Taking())
        hidden=1; WC.Mail.Collect(); SETTLE()
        assert(checks==2 and not WC.Mail.Taking() and SAID[#SAID]:find('1 more not shown',1,true))
        for i=2,100 do INBOX[i]={sender='Alt',subject='letter',money=0,items={}} end
        WC.Mail.Collect(); SETTLE(); assert(checks==2 and not WC.Mail.Taking())
        GetInboxNumItems,CheckInbox,C_Mail.CanCheckInbox=count,check,allowed
end
want("overflow: collect newly revealed money without retrying blocked contents", calls(), "money page two")
FILL() WowCompanionMarketDB.trades = {} WC.Mail.Collect(WC.Mail.House) SETTLE()
want("auction collection takes the house's mail alone", calls(), "money Auction successful: Dew | item Auction won: Tangy:5504")
FILL() FREE = 0 INBOX = { INBOX[2], INBOX[3], INBOX[1], INBOX[4], INBOX[5] } WC.Mail.Collect(WC.Mail.House) SETTLE()
want("auction collection with COD/GM before house money and full bags", calls(), "money Auction successful: Dew")
FILL() WowCompanionMarketDB.trades = {} FAILS[5504] = true WC.Mail.Collect(WC.Mail.House) SETTLE()
out = calls()
want("auction collection with FAILS refusal: asked once, house money still taken", (select(2,out:gsub("item Auction won: Tangy:5504",""))), 1)
want("auction collection with FAILS refusal: asked once, house money still taken", contains(out,"money Auction successful: Dew"), true)
want("auction collection with FAILS refusal: refused item not noted", contains(COLLECTED(),"5504"), false)
FILL() WowCompanionMarketDB.trades = {} SILENT[5504] = true WC.Mail.Collect(WC.Mail.House) SETTLE()
out = calls()
want("auction collection with SILENT refusal: asked once, job ends", (select(2,out:gsub("item Auction won: Tangy:5504",""))), 1)
want("auction collection with SILENT refusal: asked once, job ends", WC.Mail.Taking() == nil, true)
want("auction collection with SILENT refusal: refused item not noted", contains(COLLECTED(),"5504"), false)
FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')
FILL() WowCompanionMarketDB.trades = {} table.insert(INBOX, { sender = 'House', system = true, subject = 'Outbid on Tangy', money = 250 }) WC.Mail.Collect(WC.Mail.House) SETTLE()
want("an outbid's refund is taken with the house's mail", calls():match("([^|]+)$"):gsub("^ ",""), "money Outbid on Tangy")
want("and noted: outbid, its gold", COLLECTED():match("([^|]+)$"):gsub("^ ",""), "outbid nil xnil 250")
FILL() ONE = 'unanswered' local inbox = WC.Mail.Inbox() TOOK = { WC.Mail.Take(inbox[2], inbox[2].items[1], function(why) ONE = why or 'landed' end) }
want("a COD attachment taken at its press", calls(), "item COD:7")
want("a COD attachment taken at its press", TOOK[1], true)
want("a second press while it is out: busy", select(2, WC.Mail.Take(WC.Mail.Inbox()[1], nil)), "Busy")
SETTLE()
want("its COD paid", MONEY, 500)
want("its answer: landed, the take over", ONE, "landed")
want("its answer: landed, the take over", WC.Mail.Taking() == nil, true)
FILL() SAID = {} ONE = nil FAILS[9] = true local m = WC.Mail.Inbox()[5] WC.Mail.Take(m, m.items[1], function(why) ONE = why or 'landed' end) SETTLE()
want("a failed take answers its press", ONE, "Failed")
want("and says nothing in chat", #SAID, 0)
FILL() WC.Mail.Collect()
want("a take while Take all runs: busy", select(2, WC.Mail.Take(WC.Mail.Inbox()[5], nil)), "Busy")
SETTLE()
calls()
FILL() INBOX_READ = WC.Mail.Inbox()
want("delete the house's sold mail", WC.Mail.Delete(INBOX_READ[1]), true)
want("delete called on it", calls(), "delete Auction successful: Dew")
table.remove(INBOX, 1)
want("a mail no longer at its place", select(2, WC.Mail.Return(INBOX_READ[5])), "Changed")
INBOX_READ = WC.Mail.Inbox() PENDING = function() end
want("a command out: busy", select(2, WC.Mail.Return(INBOX_READ[4])), "Busy")
PENDING = nil
want("return once it is done", WC.Mail.Return(INBOX_READ[4]), true)
want("return called on it", calls(), "return stuff")
FILL() SENDSLOTS = {} STACKS = { { itemID = 4304, stackCount = 20 }, { itemID = 4304, stackCount = 5 }, { itemID = 4304, stackCount = 20 }, { itemID = 4291, stackCount = 3, isBound = true }, { itemID = 2318, stackCount = 10 } }
WC.Mail.Compose('Bank Alt', { [4304] = 40, [4291] = 10, [2318] = 10 }, 0, { [4304] = 20 })
want("short order or bound stock leaves every slot empty", #WC.Mail.Attached(), 0)
WC.Mail.Compose('Bank Alt', { [4304] = 25, [2318] = 10 }, 0, { [4304] = 20 })
want("preparing the exact order leaves the reserve", (function() local t = {} for i = 1, 12 do local x = SENDSLOTS[i] if x then t[#t + 1] = x.itemID .. 'x' .. x.stackCount end end table.sort(t) return table.concat(t, ',') end)(), "2318x10,4304x20,4304x5")
want("preparing an order names the receiver and opens Send", WC.Mail.draft.to, "Bank Alt")
want("preparing an order names the receiver and opens Send", SENT[#SENT], "MAIL_COMPOSE")
want("the attached as the page reads them", #WC.Mail.Attached(), 3)
WC.Mail.draft.money = 500 WC.Mail.draft.cod = true MONEY = 1000
local first = (function() local x = SENDSLOTS[1] return ('item %d (%d)'):format(x.itemID, x.stackCount) end)()
local _, _, review = WC.Mail.CanSend(); WC.Mail.draft.money = 501; assert(select(2, WC.Mail.Send(review)) == 'Draft changed' and not SENT_ARGS); WC.Mail.draft.money = 500
want("a send: a press, sent once", SEND_REVIEWED(), true)
want("its subject the first item's, as Blizzard's; the COD set, no money", SENT_ARGS, "Bank Alt|" .. first .. "||0|500")
want("a second press while it is out", select(2, SEND_REVIEWED()), "Busy")
PENDING = nil FIRE('MAIL_SEND_SUCCESS')
want("sent: the bus says what went", BUSHEARD.sent and (BUSHEARD.sent.to .. ' ' .. BUSHEARD.sent.cod .. ' ' .. BUSHEARD.sent.items[4304]), "Bank Alt 500 25")
want("and the draft is cleared but its receiver", WC.Mail.draft.to, "Bank Alt")
want("and the draft is cleared but its receiver", WC.Mail.draft.money, 0)
SENDSLOTS = { [1] = { itemID = 2318, stackCount = 10 } } WC.Mail.draft.money = 200 SEND_REVIEWED() PENDING = nil FIRE('MAIL_FAILED')
want("money sent as money", SENT_ARGS, "Bank Alt|item 2318 (10)||200|0")
want("a refused send says so", WC.Mail.Sending().state, "failed")
want("a refused send says so", WC.Mail.Sending().why, "Failed")
WC.Mail.draft.money = 0 MONEY = 10
want("short of postage", select(2, SEND_REVIEWED()), "Gold")
MONEY = 1000 WC.Mail.draft.to = ''
want("no receiver", select(2, SEND_REVIEWED()), "No name")
SENDSLOTS = {} CURSOR = { itemID = 2318, stackCount = 10 }
want("held, on an empty slot: attached", WC.Mail.Click(4), true)
want("held, on an empty slot: attached", WC.Mail.Attached()[1].slot, 4)
want("held, on an empty slot: attached", CURSOR == nil, true)
CURSOR = { itemID = 4304, stackCount = 5 } WC.Mail.Click(4)
want("held, on a filled slot: swapped", WC.Mail.Attached()[1].id, 4304)
want("held, on a filled slot: swapped", CURSOR and CURSOR.itemID, 2318)
CURSOR = nil WC.Mail.Click(4)
want("nothing held: taken onto the cursor", #WC.Mail.Attached(), 0)
want("nothing held: taken onto the cursor", CURSOR and CURSOR.itemID, 4304)
CURSOR = nil
SENDSLOTS = {} WC.Mail.draft.to = 'Bank Alt' WC.Mail.draft.subject = 'gold' WC.Mail.draft.money = 300 WC.Mail.draft.cod = false MONEY = 1000 SEND_REVIEWED() PENDING = nil FIRE('SECURE_TRANSFER_CANCEL')
want("a cancelled transfer ends the send", WC.Mail.Sending().state, "failed")
want("a cancelled transfer ends the send", WC.Mail.Sending().why, "Cancelled")
want("and the next press sends again", SEND_REVIEWED(), true)
PENDING = nil FIRE('MAIL_SEND_SUCCESS')
FILL() WC.Mail.draft.to = 'Bank Alt' WC.Mail.draft.subject = 'x' SEND_REVIEWED() PENDING = nil
want("a take while a send is out: busy", select(2, WC.Mail.Take(WC.Mail.Inbox()[1], nil)), "Busy")
FIRE('MAIL_SEND_SUCCESS')
SENDSLOTS = { [1] = { itemID = 2318, stackCount = 10 } } WC.Mail.draft.to = 'Bank Alt' WC.Mail.draft.cod = true WC.Mail.draft.money = 10001 * 10000
want("a COD over 10,000 gold", select(2, SEND_REVIEWED()), "COD too high")
SENDSLOTS = {} STACKS = { { itemID = 4304, stackCount = 20 }, { itemID = 4304, stackCount = 20 } } WC.Mail.draft.money, WC.Mail.draft.cod = 900, true WC.Mail.Compose('Bank Alt', { [4304] = 40 }, 0)
want("preparing an order starts a fresh mail", WC.Mail.draft.money, 0)
want("preparing an order starts a fresh mail", WC.Mail.draft.cod, false)
want("each stack into its own slot", #WC.Mail.Attached(), 2)
SENDSLOTS = {} SAID = {} SENT = {} STACKS = { { itemID = 4304, stackCount = 20 }, { itemID = 4304, stackCount = 5, refuse = true } } WC.Mail.draft.to, WC.Mail.draft.money = 'Someone Else', 700 WC.Mail.Compose('Bank Alt', { [4304] = 25 }, 0)
want("no new draft after partial attachment", WC.Mail.draft.to, "Someone Else")
want("no new draft after partial attachment", WC.Mail.draft.money, 700)
want("no new draft after partial attachment", #WC.Mail.Attached(), 1)
want("no new draft after partial attachment", CURSOR.stackCount, 5)
want("no new draft after partial attachment", SAID[#SAID], "Mail: attachment refused. Review the draft.")
CURSOR = nil
SAID = {} SENDSLOTS = {} STACKS = {} WC.Mail.Compose('Bank Alt', { [4304] = 40 }, 0)
want("nothing left to send says so", SAID[#SAID], "Mail: need 40 of item 4304 after reserves.")
SENDSLOTS = {} STACKS = { {itemID=4304, stackCount=20} } WC.Mail.Compose('Bank Alt',{[4304]=8},70,nil,42)
want("only the outstanding units and money staged", SENDSLOTS[1].stackCount, 8)
want("only the outstanding units and money staged", WC.Mail.draft.money, 70)
WC.Mail.Compose('Another Alt', {}, 10)
want("an attached envelope keeps its recipient", WC.Mail.draft.to, "Bank Alt")
SEND_REVIEWED() PENDING=nil FIRE('MAIL_SEND_SUCCESS')
want("receipt names the preparing errand", BUSHEARD.sent.by, 42)
SENDSLOTS={} WC.Mail.Compose('Bank Alt',{},50)
want("money alone ready for review", WC.Mail.CanSend(), true)
WC.Mail.draft.money = 50 FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo)
want("the mailbox closing clears the draft", WC.Mail.draft.money, 0)
want("the mailbox closing clears the draft", WC.Mail.draft.to, "")
FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo)
SENDSLOTS = {} WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money, WC.Mail.draft.cod = 'Bank Alt', 'late', 30, false MONEY = 1000 BUSHEARD.sent = nil SEND_REVIEWED() PENDING = nil FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo) FIRE('MAIL_SEND_SUCCESS')
want("an answer while the mailbox is shut is the send's", WC.Mail.Sending().state, "sent")
want("an answer while the mailbox is shut is the send's", BUSHEARD.sent and BUSHEARD.sent.money, 30)
FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo) SENDSLOTS = {} WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money = 'Bank Alt', 'lost', 40 BUSHEARD.sent = nil SEND_REVIEWED() PENDING = nil FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo) FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo)
want("unanswered as the mailbox opens again: unknown", WC.Mail.Sending().state, "unknown")
want("unanswered as the mailbox opens again: unknown", WC.Mail.Sending().why, "Delivery unknown")
WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money = 'Bank Alt', 'next', 10
want("and nothing waits on it", (function(...) local t = {} for _, q in ipairs({ ... }) do local ok, why = q() t[#t + 1] = ok and 'yes' or why end return table.concat(t, ' ') end)(WC.Mail.CanSend, WC.Mail.CanClick, WC.Mail.CanCompose), "yes yes yes")
FIRE('MAIL_SEND_SUCCESS')
want("an answer heard after is never credited", WC.Mail.Sending().state, "unknown")
want("an answer heard after is never credited", BUSHEARD.sent, nil)
WC.Mail.Composing(true)
want("composing: a bag item used goes into the mail", SHOWING, true)
calls()
FILL() WowCompanionMarketDB.trades = {} WC.Mail.Collect() TICK(1) FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo) TICK(2)
want("the mailbox closing ends a collect, a take not read back not counted nor noted", SAID[#SAID], "Mail: took 0. The mailbox closed.")
want("the mailbox closing ends a collect, a take not read back not counted nor noted", COLLECTED(), "")
FIRE('MAIL_FAILED'); FIRE('MAIL_INBOX_UPDATE')
