local D = WC.Travel.Data
local cases = {}
local function point(c,x,y,z,ze) return {c=c,x=x,y=y,z=z,ze=ze} end
local function add(name,from,to,side,run)
    local r = {name=name, from=from, to=to, side=side or "Horde", run=run or 7}
    cases[#cases+1]=r
    return r
end

-- Exercise every directed pair of distinct shores, including intermediate stops.
for id,tr in pairs(D.transports) do
    local shores={}
    for i,a in ipairs(tr.docks or {}) do shores[a]=shores[a] or i end
    for a,i in pairs(shores) do
        for b,j in pairs(shores) do
            if a~=b then
                local r=add(("t%d-%d-%d"):format(id,i,j),a,b,tr.side=="Alliance" and "Alliance" or "Horde")
                r.direct=WC.Travel.TransportEstimate(id,i,j)
            end
        end
    end
end
local tram = D.transfers[176080]
for i=1,2 do
    add("tram-"..i,tram.stops[i],tram.stops[3-i],"Alliance").direct=tram.seconds
end
local fm = D.nodes
for _,pair in ipairs({{23,22},{22,23},{23,25},{25,23},{2,6},{6,2}}) do
    local i,j=unpack(pair)
    local r=add("flight-"..i.."-"..j,fm[i],fm[j],fm[i].side=="A" and "Alliance" or "Horde")
    r.known={i,j}
    r.direct=WC.Travel.Flight(i,j,function(n) return n==i or n==j end)
end
local org,ah=point(1,1707.59,-4295.71,30.9),point(1,1670.70,-4436.90,18.5)
-- Harvest interactions 512156 -> 512228 (merchant to Cenarion Hold mailbox)
-- and 427428 (Orgrimmar mailbox). Keep each observation's own coordinates.
add("cenarion-mailbox",point(1,-6858.2001953125,755.79998779297,42.1,.07),point(1,-6837.7001953125,735,42,.07))
add("orgrimmar-mailbox",ah,point(1,1660.3000488281,-4430.5,17.2,.07))
-- Six Harvest jump records for spell 8690 have this same Orgrimmar landing.
local inn=point(1,1635.2335129411804,-4443.404852621094,15.4)
inn.name="Hearthstone"
add("inn",ah,inn)
add("from-inn",inn,ah)
add("hearth",point(1,300,-4700),ah).home=inn
add("to-flight",point(1,-7619.8,1392.2),point(1,-7126.2,-3799.8,9.078)).known=masters
add("org-to-bluff",org,point(1,-1250,60)).known=masters
add("ragefire",org,point(389,0,0))
add("caverns",point(1,-450,-2650),point(43,0,0))
add("gnomeregan",point(0,-5590,460),point(90,0,0),"Alliance")
for _,id in ipairs({43,90,389}) do
    local e=D.entrances[id]
    add("approach-"..id,point(e.c,e.x-7,e.y),point(id,0,0),id==90 and "Alliance" or "Horde")
end
add("corpse-elwynn",point(0,-9462,62,56),point(0,-8832.77,478.62),"Alliance").ghost=true
add("corpse-barrens",point(1,-350,-2500,95),point(1,-680,-2820)).ghost=true
add("zephras",point(2991,1961.98,1001.91,663.5),point(2991,1856.9,576.95,645.31),"Alliance")
add("ferry-mounted",fm[41],D.transports[303].docks[2],"Alliance",14).via=D.transports[303].docks[1]
add("harbor",point(0,-3792.26,-783.29,9.06),point(1,-3828,-4517,10.6),"Alliance")
-- Exercise both ends wherever the exit disk contains the opposite stop.
for i,link in ipairs(D.passages) do
    local a,b=unpack(link.stops)
    if (a.x-b.x)^2+(a.y-b.y)^2<=link.halfWidth^2 then
        add("passage-"..i.."-1",a,b)
        add("passage-"..i.."-2",b,a)
    end
end
add("pier-lip",point(0,-3884.5,-660,8.154),D.transports[292].docks[1],"Alliance")
add("pier-return",point(0,-3884.5,-659.5,8.163),point(0,-3792.26,-783.29,9.06),"Alliance")
add("capitals",point(0,-8832.77,478.62,109.62),point(0,-4821.78,-1155.44,502.21),"Alliance")
add("tower",ah,point(1,1676,-4316))
add("lift",point(1,-1556.6,145.3,-7.9),point(1,-1197.21,29.71,176.95))
for _,a in ipairs({{"coast",point(1,300,-4700),point(1,-800,-4900)},
                   {"barrens",point(1,-450,-2650),point(1,-2350,-1950)},
                   {"silithus",point(1,-7740.01,1495.98),point(1,-6811.39,836.74)}}) do
    for _,move in ipairs({"follow","overshoot","wrong","stand","mount"}) do
        add(a[1].."-"..move,a[2],a[3]).move=move
    end
end
return cases
