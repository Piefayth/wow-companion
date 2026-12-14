"""Exercise the published search pages, nearest services and quote boundaries."""
from harness_compendium import setup


def main():
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute("""
        local c = HarvestChecklist
        local S, FX, L, R = c.BookStore, c.BookIndex, c.BookListModel, c.Game
        c.Read()
        BOOKPAGE:Show()
        BOOKPAGE:GetScript("OnShow")(BOOKPAGE)
        local function settle()
            for i=1,5000 do
                TICK(1/60, true)
                if FX.built and FX.claimsDone and not FX.job then return end
            end
            error(c.LoadLog.jobError or "index did not settle")
        end
        settle()
        FX.SHOWN = 2
        for i=1,5 do c.Find.Set(FX.ix, "item:"..(681000+i), {name={"testpageturn"}}) end
        FX.search("testpageturn")
        S.wake()
        local function page(first, count, step)
            settle()
            assert(FX.n == 5 and #FX.top == count, FX.n)
            local nextRow, prevRow
            for i, hit in ipairs(FX.top) do assert(hit.item == 681000+first+i-1, hit.item) end
            for _, row in ipairs(L.homeItems({}).items) do
                if row.key == "page:1" then nextRow=row end
                if row.key == "page:-1" then prevRow=row end
            end
            assert((nextRow ~= nil) == (first+count <= 5))
            assert((prevRow ~= nil) == (first > 1))
            if step then (step == 1 and nextRow or prevRow).action.fn() end
        end
        page(1,2,1)
        page(3,2,1)
        page(5,1,-1)
        page(3,2,-1)
        page(1,2)

        local a, b = {npc=81,maps={[MAP]=1}}, {npc=82,maps={[MAP]=1}}
        FX.ans = {[a]={repair="yes"}, [b]={repair="unchecked"}}
        local placeOf=S.placeOf
        for _, order in ipairs({{a,b},{b,a}}) do
            S.placeOf=function(e)
                local _,x,y=c.BookFormat.player()
                return {spots={{x=x+(e==a and 100 or 10),y=y}},areas={}}
            end
            local r = L.nearestAll(order).repair
            assert(r.best.e==a and r.near.e==b and r.here==1 and r.unchecked==1)
        end
        S.placeOf=placeOf
        assert(FX.answers({npc=81,vendor={}},FX.pick("vendor"))=="yes")
        C_QuestLog.GetNumQuestLogEntries=function() return 3 end
        C_QuestLog.GetInfo=function(i) return {questID=i,isHeader=i==1,isHidden=i==3} end
        C_QuestLog.ReadyForTurnIn=function() return true end
        local log = R.QuestLog()
        assert(#log==1 and log[1].id==2 and log[1].ready)
        Enum.TooltipDataType = {Item=1,Spell=2,Quest=3}
        GameTooltip.IsShown=function() return true end
        for k, name in ipairs({"item","spell","quest"}) do
            GameTooltip.GetTooltipData=function() return {type=k,id=123} end
            assert(R.Context()==name..":123")
        end

        local M = c.BookMarket
        local scan = {taken=1,items={[1]="2,100,3,abc;4,80,3,def"}}
        local look = {full=true,house="Horde",id=1,at=2,rows={
            {each=9,units=1,link="abc",auctionID=40},
            {each=1,units=3,link="abc",auctionID=41,mine=true},
            {each=3,units=1,link="def",auctionID=42}}}
        local function home() return "Horde" end
        c.Sources.Market=function() return {Home=home, Open=home, Latest=function() return scan end,
            Version=function(link) return link end} end
        c.Sources.Trade=function() return {FreshItem=function() return look end} end
        local q=M.depth("Horde",1,"abc")
        assert(q.current and q.units==1 and q.rows[1].each==9 and q.at==2)
        assert(not M.depth("Neutral",1,"abc").current)
        look.partial=true
        q=M.depth("Horde",1,"abc")
        assert(not q.current and q.units==2 and q.rows[1].each==50 and q.at==1)
        look.partial, look.rows=false, {}
        assert(M.depth("Horde",1).units==0)
        M.fresh()
        M.summary[1]=true
        scan={taken=1,items={}}
        M.fresh()
        assert(M.summary[1])
        scan.taken=3
        M.fresh()
        assert(not M.summary[1])
    """)
    print("Search, services, context, quests and market depth passed")


if __name__ == "__main__":
    main()
