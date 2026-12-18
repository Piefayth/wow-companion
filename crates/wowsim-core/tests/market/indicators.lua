WC.Style.HeadIndicator({ key = "house", order = 1, icon = function()
                local house = WC.Market.Open() or WC.Market.Home()
                return house == "Neutral" and [[Interface\Icons\INV_Misc_Coin_02]] or [[Interface\Icons\INV_BannerPVP_01]] end,
            state = function() return WC.Market.Open() ~= nil end })
        WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
            state = function() return WC.Mail.Open(), (HasNewMail and HasNewMail()) and true or false end })
