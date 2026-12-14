-- WC.Trade, begun with how every text of ours for the agents says money: pure, no game calls, so
-- the tools load it to check their own words against it (Trade.lua adds the rest of WC.Trade).
WC.Trade = WC.Trade or {}
local T = WC.Trade

-- Copper as coins, each named: 31046 "3g10s46c", 310 "3s10c", 50000 "5g", 0 "0c", -310 "-3s10c";
-- a fraction rounds to the copper. The tools' twin is tools/game.py's money
-- (tools/test_money_words.py holds them alike): the icons GetMoneyString names coins with are
-- stripped from a strip read, and "3 10" was read as 3g10s.
function T.Coins(copper)
	local c = math.floor((copper or 0) + 0.5)
	local sign = c < 0 and "-" or ""
	c = math.abs(c)
	local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
	local out = (g > 0 and (g .. "g") or "") .. (s > 0 and (s .. "s") or "")
	return sign .. out .. ((k > 0 or out == "") and (k .. "c") or "")
end
