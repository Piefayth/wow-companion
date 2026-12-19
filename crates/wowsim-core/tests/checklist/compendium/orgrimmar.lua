local OLD,NEW={},{}
for npc,pins in pairs({[6929]="501.2,669.5;527.6,685.6;540,681.3;540.6,690.7;541.1,684.4",
        [3310]="451,638.6",[3313]="",[2857]="",[5606]=""}) do
    local key=npc..":1454"
    OLD[key]=ENTRY(pins,50,50)
    NEW[key]=ENTRY("110,210",27,52):gsub(",calm,1,0",",calm,1,0,solve,2,4,none,0")
end
local C,map=HarvestChecklist,1454
local S,T=C.BookStore,C.Places
C.Read()
for i=1,200 do TICK(.05,true); if C.Ready() then break end end
assert(C.Ready())
local f=T.Facts()
C.Facts=function() return f end
C.Game.PlayerMap=function() return map end
C.Game.PlayerPlace=function() return 0.1,0.1 end
T.Add(f,{kind="session",schema=22,start="login",nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",
    nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},1,1)
local cases={{6929,540,683.7,"direct_window"},{3310,452.9,643.2,"direct_window"},
             {3313,481,802.5,"eg_window"},{2857,758,246,"eg_window"},{5606,545.3,683.5,"range"}}
local aim
WC.Aim.Set=function(_,_,list) aim=list[1] end
WC.Aim.Hold=function() end
WC.Aim.Holds=function() return true end
WC.Aim.Arrived=function() return false end
C.Fused.MergeLive=function() error("standing spot scheduled a heat merge") end
for _,case in ipairs(cases) do
    local id,x,y,source=unpack(case)
    local personal=C.Book.blank(id)
    personal.maps[map]=1
    S.book.npcs[id]=personal
    if source=="direct_window" then
        T.Add(f,{kind="dialog",src="npc",what=id==3310 and "taxiNode" or "gossip",id=id,map=map,x=x,y=y},2,1)
    elseif id~=3313 then
        T.Add(f,{kind="edge",edge="in",loading=false,dead=false,npc=id,life=id,map=map,x=x,y=id==2857 and 241 or y,
            near=15,combat=false,threat=-1,tap=false,mine=false,speed=0},2,1,45)
    end
    local e=S.entry("npc",id)
    for _,entries in ipairs({OLD,NEW}) do
        CompendiumPlaces={mine={schema=4,step=4,journal={},maps={[map]=PACK_MAP},entries=entries}}
        local header=assert(C.Fused.Header(id,map))
        if entries==NEW then assert(header.meta.origin=="solve" and header.meta.support>0) end
        local p=RESOLVE(e,map)
        assert(p.source==source and #p.spots==1,id)
        local sub=C.BookPlaces.subject(e,map,p)
        local layers={marks={}}
        C.BookLayers.placeLayers(sub,layers,"map",true)
        assert(#layers.marks==1 and not layers.heatKey and not layers.drawn,id)
        local panel=PROVIDED.compendium.map("npc",id,map)
        assert(panel.place and #panel.marks==1 and #panel.areas==0,id)
        local spawn=PROVIDED.itemSource.npc(id).spawns[1]
        local info=PROVIDED.compendium.thing("npc",id)
        local row=C.BookPlaces.thingRow(e,map,true,100,100)
        assert(math.abs(spawn.yards-row.dist)<1e-6 and info.away==spawn.yards,id)
        aim=nil
        WowCompanionCompendium.BookGuide.start(sub)
        for _,pt in ipairs({spawn,panel.place,panel.marks[1],info.spots[1],assert(aim)}) do
            assert(math.abs(pt.x*10-x)<1e-6 and math.abs(pt.y*10-y)<1e-6,id)
        end
    end
end
