local house, pending = "Horde", {}
WC.Market={Open=function() return house end, Home=function() return "Horde" end}
WC.Trade={LookItem=function(id, done) pending[#pending+1]=done end}
local a={kind="thing",key="item:1"}
local b={kind="thing",key="item:2"}
CLEAR_DIRTY(); MK.priceVisit(a); MK.priceVisit(a); MK.priceVisit(a,true)
assert(MK.visit.wait and #pending==1 and LIST_DIRTY())
MK.priceVisit(b)
pending[1]({house=house,id=1,at=10,rows={{each=100}}})
assert(MK.visit.wait and MK.visit.id==2)
CLEAR_DIRTY()
pending[2](nil,"timeout"); assert(not MK.visit.wait and LIST_DIRTY() and MK.quoteWords(MK.visit)=="No current quote")
MK.priceVisit(b,true); assert(#pending==3)
pending[3]({house=house,id=2,at=11,full=true,total=0,rows={}})
assert(MK.quoteWords(MK.visit)=="None listed")
MK.priceVisit(b,true)
pending[4]({id=2,at=12,house=house,rows={{each=30}},total=4})
assert(not MK.visit.look and MK.quoteWords(MK.visit)=="No current quote")
MK.priceVisit(b,true)
local look={id=2,at=12,house=house,full=true,rows={{each=30}},total=4}
pending[5](look); assert(MK.visit.look==look)
local reads={{t=9,low=20,gone=2}}
WC.ChartQuote(reads,look,"Neutral",2); WC.ChartQuote(reads,look,house,1); assert(#reads==1)
WC.ChartQuote(reads,look,house,2); WC.ChartQuote(reads,look,house,2)
assert(#reads==2 and reads[2].t==12 and reads[2].low==30 and reads[2].live and not reads[2].gone)
house=nil; MK.priceVisit(b); assert(not MK.visit and #pending==5)
house="Neutral"; MK.priceVisit(b);pending[6](look);assert(not MK.visit.look)
house=nil; local top={kind="chart",item=2,house=MK.chartHouse()}
MK.priceVisit(top);assert(top.house=="Horde")
house="Neutral";MK.priceVisit(top);assert(not MK.visit and #pending==6)
top.house=house;MK.priceVisit(top);assert(MK.visit.wait and #pending==7)
