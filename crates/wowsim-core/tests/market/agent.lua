local agent=WC.AgentCode
        WC.AgentCode=function() return SECRET or AGENT or agent() end
        WC.Pressing=function() return true end
Market={Wrap=function(api) return api end, OnOwnTrades=function() end}
