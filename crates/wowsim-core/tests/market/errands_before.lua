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
