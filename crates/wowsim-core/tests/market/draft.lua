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
        WC.Trade.Me = function() return "Me" end
        WC.Trade.Record = function() return {} end
        WC.House = { Pays = function(t) return t end }
        WC.Style = { HeadIndicator = function() end, RedrawHeadIndicators = function() end }
        local send = WC.Send
        WC.Send = function(msg, ...)
            send(msg)
            if msg == "MAIL_SENT" then HEARS.MAIL_SENT(...) end
        end
