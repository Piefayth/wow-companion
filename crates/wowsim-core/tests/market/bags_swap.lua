for _, change in ipairs({function() cursor="item" end, function() guid="other" end,
                function() combat=true end}) do
            cursor, guid, combat = nil, "original", false
            WCSwapBag(10, 1)
            assert(tick,said)
            change()
            tick(nil,1)
            assert(not tick and not cleared and pickups==0 and said:find("bags or cursor changed"),said)
        end
