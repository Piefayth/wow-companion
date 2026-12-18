local use,has=WC.Use,WC.Has
WC.Use=function(k) if k=="nav" then return {aim=function() return "accepted" end} end return use(k) end
WC.Has=function(k,m) return k=="nav" and m=="aim" or has(k,m) end
