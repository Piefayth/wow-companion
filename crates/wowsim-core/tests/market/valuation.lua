local p=providers.price
C_AuctionHouse.GetItemKeyInfo=function() return nil end
WC.Market.Latest=function() return {taken=1,items={[77]="1,500,2,5;1,300,2"}} end
local version,plain=link(77,{5}),link(77,{})
assert(p.auction(version)==500 and p.kind(version)=="77:5" and p.auction(plain)==300 and p.kind(plain)=="77")
-- the last price known: of that exact version, the newer of its kept look and the scans that list
-- it; only a commodity, which has one version, goes on to the history
do
	local kept, reads = {}, 0
	local scans = { { taken = 100, items = { [77] = "2,900,2;1,300,2;1,500,2,5" } }, { taken = 200, items = { [77] = "1,310,2", [78] = "1,0,2" } } }
	WC.Market.Latest = function() return scans[#scans] end
	WC.Market.Scans = function() reads = reads + 1 return scans end
	WC.Market.LastLow = function(_, id) if id == 78 then return 42, 50 end end
	WC.Trade.Kept = function(as) return kept[as] end
	local function last(l, as, commodity)
		local each, at = p.last(l, as, commodity)
		return tostring(each) .. "@" .. tostring(at)
	end
	want("last, plain", last(plain, 77), "310@200")
	want("last, a version the newest scan lacks", last(version, "77:5"), "500@100")
	want("last, another version", last(link(77, { 6 }), "77:6"), "nil@nil")
	want("last, a commodity from the history", last(link(78, {}), 78, true), "42@50")
	want("last, not a commodity", last(link(78, {}), 78), "nil@nil")
	local before = reads
	last(plain, 77)
	want("last, the scans read once", reads, before)
	kept[77] = { at = 150, rows = { { each = 280 } } }
	want("last, a look older than the scan", last(plain, 77), "310@200")
	kept[77] = { at = 250, rows = { { each = 290 }, { each = 280 }, { each = 0 }, { each = 5, link = version } } }
	want("last, a newer look", last(plain, 77), "280@250")
	want("lowest, a version", p.lowest(kept[77], version), 5)
	kept[77].rows = {}
	want("last, a newer look with none up", last(plain, 77), "310@200")
	scans[3] = { taken = 300, items = { [77] = "1,320,2" } }
	want("last, a new scan", last(plain, 77), "320@300")
end
STACK={[5]=20,[6]=1,[7]=20,[8]=20,[9]=20}
local book={[5]="1,713,2;111,156066,2;1,713,2;7,9835,2;30,0,2",[6]="1,400,2;1,50,2",[7]="1,50,2;2,201,2",[8]="2,0,2",[10]="1,500,2"}
local many={}
for i=21,1,-1 do table.insert(many,"1,"..i..",2") end
book[9]=table.concat(many,";")
local scan={taken=123,items=book}
WC.Market.Latest=function() return scan end
assert(p.valuation(5)==1406 and p.valuation(6)==50 and p.valuation(7)==100.5)
assert(p.valuation(8)==nil and p.valuation(9)==20 and p.valuation(10)==nil)
local _,_,_,label,units,stack=p.valuation(7)
assert(label=="Thin" and units==3 and stack==20)
WowCompanionMarketDemand = { at = 456, Horde = { [5] = { clearing = 1440.25 } } }
local price, house, at = p.valuation(5)
assert(price == 1440.25 and house == "Horde" and at == 456 and p.auction(5) == 713)
assert(p.valuation(5, "Alliance") == 1406)
WowCompanionMarketDemand = nil
WC.Market.Latest = function() return { taken = 789, items = { [5] = "20,30000,2" } } end
assert(p.valuation(5) == 1500)
-- The simulator exposes date but its clock has no calendar-to-epoch conversion.
local calendar=date
function date(fmt,t) return calendar("!"..fmt,t) end
function time(t)
 local year,month=t.year,t.month
 if month<=2 then year,month=year-1,month+12 end
 local days=365*year+math.floor(year/4)-math.floor(year/100)+math.floor(year/400)
 days=days+math.floor((153*(month-3)+2)/5)+t.day-719469
 return days*86400+(t.hour or 12)*3600+(t.min or 0)*60+(t.sec or 0)
end
WC.Style = { Money = function(c) return c .. "c" end, Count = function(n) return tostring(n) end, Ago = function() return "1 h ago" end }
WC.Market.Home = function() return "Horde" end
WC.Market.Open = function() return nil end
WC.Market.Latest = function() return { taken = 1796900000, items = { [5] = '20,2000,2;10,1500,2' } } end
WC.Market.Evidence = function() return { normal = 120, sold = 110, gone = 30, perDay = 15, days = 2 } end
WC.Market.Series = function() return { { taken = 1796900000, low = 100 }, { taken = 1796900000 + 86400, low = 120 },
    { taken = 1796900000 + 7 * 86400, low = 140 }, { taken = 1796900000 + 86400 + 3600 } } end
local market=providers.market
local function lines(house)
 local said,count={},{}
 for _,l in pairs(market.lines(5,house)) do
  said[l.text]=l.value==nil or l.value
  count[l.text]=l.count
 end
 return said,count
end
local said,count=lines("Horde")
for k,v in pairs({["HORDE MARKET"]="1 h ago",Floor="100c",["Stack depth"]="100c",Usual="120c",Listed="30 (2)",["Left the house"]="30 in 2 d",["Left at (median)"]="110c",["Sold, expired or cancelled"]=true}) do want(k,said[k],v) end
for _,t in ipairs({1796900000,1796900000+86400}) do
 local day=date("%A",t)
 assert(count[day]=="2 reads" and said[day]=="120c")
end
assert(said["FLOOR BY WEEKDAY"]~=nil and said["Reads by weekday"]==nil)
WC.Market.Latest = function() return { taken = 1796900000, items = { [5] = '3,0,2' } } end
WC.Market.Series = function() return { { taken = 1796900000 } } end
local bid=market.item(5)
assert(bid.floor==nil and bid.auctions==1 and bid.listed==3 and bid.bidOnly==3)
local facts={}
for _,row in pairs(market.lines(5)) do facts[row.text]=row.value end
assert(facts.Floor=="Bid only" and facts.Usual==nil)
WC.Market.Latest=function() end
assert(lines("Horde")["No read of this house yet"]~=nil)
