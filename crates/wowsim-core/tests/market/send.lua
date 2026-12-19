FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.MailInfo)
        WC.Mail.draft.to, WC.Mail.draft.subject = "Bank Alt", "Hello"
        function doSend() return WC.Press("test", function() assert(WC.Mail.Send(select(3, WC.Mail.CanSend()))) end) end
        doSend()
        FIRE("MAIL_SEND_SUCCESS")
want("after our own Send succeeds: recipient kept for next To field, draft marked done (kept)", WC.Mail.draft.to, "Bank Alt")
want("after our own Send succeeds: recipient kept for next To field, draft marked done (kept)", WC.Mail.draft.subject, "")
want("after our own Send succeeds: recipient kept for next To field, draft marked done (kept)", WC.Mail.draft.kept, true)
local M, E = WC.Mail, WC.Errands
        local cod, count, link = 10, 3, "item:25:a"
        GetInboxNumItems = function() return 1, 1 end
        InboxItemCanDelete = function() return true end
        GetInboxHeaderInfo = function() return nil,nil,"Someone","Hello",0,cod,30,1,false,nil,nil,true,false end
        GetInboxItem = function(_, i) if i == 1 then return "Kit",25,nil,count end end
        GetInboxItemLink = function() return link end
        C_Container = { CalculateTotalNumberOfFreeBagSlots = function() return 1 end }
        TakeInboxItem = function() error("stale mail dispatched") end
        local m = M.Inbox()[1]
        assert(M.CanTake(m, m.items[1]))
        local function changed()
            WC.Press("take", function() assert(not M.Take(m, m.items[1])) end)
        end
        cod = 20
        changed()
        cod, count = 10, 1
        changed()
        count, link = 3, "item:25:b"
        changed()
        GetInboxNumItems = function() return 0,0 end
        local id = assert(E.Add{ text="Mail", done={sent={to="Bank Alt",items={[25]=3},money=75}} })
        HasSendMailItem = function(i) return i == 1 end
        GetSendMailItem = function() return "Kit", 25, nil, 3 end
        local link = "item:25:a"
        GetSendMailItemLink = function() return link end
        M.draft.to, M.draft.money, M.draft.by = "Bank Alt", 75, id
        local _, _, review = M.CanSend()
        link = "item:25:b"
        local function changed() WC.Press("changed", function() assert(not M.Send(review)) end) end
        changed()
        M.draft.money = 1.5
        assert(not M.CanSend())
        M.draft.money = 75
        doSend()
        FIRE("MAIL_CLOSED")
        assert(not M.Open() and M.Sending().state == "out")
        FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
        assert(M.Sending().state == "unknown" and select(2, M.CanSend()) ~= "Busy")
        M.draft.to = "New draft"
        FIRE("MAIL_SEND_SUCCESS")
        assert(M.Sending().state == "unknown")
        assert(M.draft.to == "New draft" and not E.Get(id).doneAt and SENT.MAIL_SENT == 1)
