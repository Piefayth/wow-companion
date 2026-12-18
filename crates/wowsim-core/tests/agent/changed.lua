local Style = {}
WC.Style = Style
Style.GOLD = { 0.5, 0.8, 0 }
Style.NEW = "new field"
function Style.Name() return "new " .. Style.GOLD[1] end
function Style.Remember(v) Style.remembered = v end
