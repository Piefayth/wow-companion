//! Closest reachable approach (`T.Approach`, `Plan.lua`, `T.Locate`, `Arrow.lua`).

#[macro_use]
extern crate wc_tickets;

use std::collections::HashSet;
use std::path::PathBuf;

use wc_nav::bake::CS;
use wc_nav::geometry::TILE;
use wc_nav::{harness, mesh};

fn checkout() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

#[test]
fn approach_visit_decks() {
    let root = checkout();
    let mut hole = |x: f64, y: f64| (100.0..120.0).contains(&x) && (100.0..120.0).contains(&y);
    let mut tris = harness::ground(
        0.0,
        -20.0,
        TILE + 20.0,
        -20.0,
        TILE + 20.0,
        16.0,
        0.0,
        0.0,
        Some(&mut hole),
    );
    tris.extend(harness::slab(124.0, 140.0, 92.0, 124.0, 12.0, 0.0, true));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = harness::game(&root, &m, false).unwrap();
    lua.load(
        r#"
        local T = WC.Travel
        local words = T.UNKNOWN_FLOOR .. ": lower or upper"
        local low, high = {c=1,x=88,y=108,span=25}, {c=1,x=128,y=108,span=25}
        for _, visits in ipairs({{low, high}, {high, low}}) do
            local pin = {c=1,x=108,y=108,key="goal",locationKind="npc",visits=visits}
            local j = T.Plan({c=1,x=135,y=108,z=12}, pin, nil, {run=7,swim=4.72}, {}, "Horde")
            while not j.Step(function() return true end) do end
            local last = j.legs and j.legs[#j.legs]
            assert(last and last.kind == "split" and last.name == words or not j.legs and j.reason == words,
                tostring(j.reason or last.kind .. " " .. tostring(last.name)))
        end
        "#,
    )
    .exec()
    .unwrap();
}

/// A deck is a storey and keeps every visit's place that names it: ground and a balcony over it (one component, by a
/// ramp), one visit over both and one on the ground beyond the balcony, are two decks, the visit over both on each,
/// and the visit beyond is a place of its own storey's deck (review 10's R2: a preference kept the stacked visit's
/// place and dropped the lone visit's).
#[test]
fn approach_lone_visit_deck() {
    let root = checkout();
    let mut tris = harness::ground_default(0.0);
    tris.extend(harness::slab(80.0, 120.0, 90.0, 130.0, 8.0, 7.5, true));
    tris.extend(harness::ramp(60.0, 80.0, 100.0, 110.0, 0.0, 8.0));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = harness::game(&root, &m, false).unwrap();
    lua.load(
        r#"
        local T = WC.Travel
        local words = T.UNKNOWN_FLOOR .. ": lower or upper"
        local over = {c=1,x=100,y=110,span=300}
        local ground, balcony
        -- the decks T.Approach gives, each as its places' polygons and points
        local function plan(visits)
            local pin = {c=1,x=100,y=110,key="goal",locationKind="npc",visits=visits}
            local approach, decks = T.Approach
            T.Approach = function(...)
                local resume = approach(...)
                return function(...)
                    local done, goal, why, d = resume(...)
                    decks = d or decks
                    return done, goal, why, d
                end
            end
            local j = T.Plan({c=1,x=150,y=150,z=0}, pin, nil, {run=7,swim=4.72}, {}, "Horde")
            while not j.Step(function() return true end) do end
            T.Approach = approach
            local last = j.legs and j.legs[#j.legs]
            assert(last and last.kind == "split" and last.name == words or not j.legs and j.reason == words,
                tostring(j.reason or last.kind .. " " .. tostring(last.name)))
            assert(decks and #decks == 2, "two decks")
            local where = {}
            for i, deck in ipairs(decks) do
                for _, q in ipairs(deck) do where[("%d/%d/%.17g/%.17g"):format(q.a, q.p, q.x, q.y)] = i end
            end
            return where
        end
        local function at(q, x, y) return ("%d/%d/%.17g/%.17g"):format(q.a, q.p, x, y) end
        local where = plan({over})
        -- (the walking map read by the plan)
        ground, balcony = T.Locate(1, 100, 110, 0), T.Locate(1, 100, 110, 8)
        assert(ground and balcony and ground.p ~= balcony.p, "ground and balcony")
        assert(where[at(ground, 100, 110)] and where[at(balcony, 100, 110)]
            and where[at(ground, 100, 110)] ~= where[at(balcony, 100, 110)], "the visit over both on each deck")
        -- (Recast's ground polygons are large: the visit beyond stands on ground polygons the other's ground is not)
        local lone = 0
        for _, xy in ipairs({{150,110},{300,300},{60,300},{300,60},{20,20},{200,110},{100,200},{100,40}}) do
            local beyond = {c=1,x=xy[1],y=xy[2],span=300}
            local on = T.Locate(1, xy[1], xy[2], 0)
            if on and on.p ~= ground.p then
                lone = lone + 1
                for _, visits in ipairs({{over, beyond}, {beyond, over}}) do
                    where = plan(visits)
                    assert(where[at(ground, 100, 110)] and where[at(balcony, 100, 110)]
                        and where[at(ground, 100, 110)] ~= where[at(balcony, 100, 110)], "the visit over both on each deck")
                    assert(where[at(on, xy[1], xy[2])], ("the visit at %d, %d kept"):format(xy[1], xy[2]))
                end
            end
        end
        assert(lone > 0, "every visit beyond on the other's ground polygon")
        "#,
    )
    .exec()
    .unwrap();
}

#[test]
fn approach_footing() {
    let root = checkout();
    let mut deck = harness::ground_default(0.0);
    deck.extend(harness::slab(100.0, 140.0, 100.0, 140.0, 20.0, 19.0, true));
    let m = harness::one_scene(&root, deck, vec![], &[]).unwrap();
    let lua = harness::game(&root, &m, true).unwrap();
    lua.globals().set("REACH", mesh::REACH).unwrap();
    lua.load(
        r#"
        local T, p = WC.Travel, Player
        local from = {}
        local plan = T.Plan
        function T.Plan(h, g, ...) from[#from + 1] = h return plan(h, g, ...) end
        local words
        for _, m in ipairs(Made) do if m.kind == "FontString" then words = words or m end end
        local loads = 0
        local inflate = T.Game.Inflate
        T.Game.Inflate = function(s) loads = loads + 1 return inflate(s) end
        local function frame() ARROW_FRAME:OnUpdate(1 / 60) end
        local function tick(dx) p.north = p.north + dx frame() RunJobs(100) end
        local function aim(x)
            Maps[3000] = { name = "here", cont = 1, north0 = x, west0 = 120 }
            PROVIDED.aim(3000, 0, 0, "here")
        end
        -- 12 yd off the map's mesh, over a tile with none: routed from the nearest walkable spot (the player's rule,
        -- 2026-12-16), its ADT read in a fight
        p.north, p.west, p.speed = -12, 120, 7
        Fight = true
        local n = loads
        aim(40)
        for i = 1, 200 do tick(.01) if ROUTES[#ROUTES].lines then break end end
        assert(loads > n, "not read in a fight")
        assert(ROUTES[#ROUTES].lines, "no way from off the mesh in a fight: " .. words:GetText())
        Fight = false
        PROVIDED.release()
        local replies = {}
        Harvest = { Height = function(done) replies[#replies + 1] = done return true end }
        p.north = 120
        local planned = #from
        aim(160)
        for i = 1, 20 do frame() RunJobs(100) end
        assert(#replies == 1 and #from == planned, "two floors: Harvest asked " .. #replies .. " times, " .. (#from - planned) .. " plans before its height")
        replies[1](20)
        for i = 1, 60 do frame() RunJobs(100) if ROUTES[#ROUTES].lines then break end end
        assert(from[#from].z == 20 and ROUTES[#ROUTES].lines, "the height not the walk's start")
        local at = T.Locate(1, 115, 120, 20)
        assert(at and T.Locate(1, 118.1, 120, nil, at) and T.Locate(1, 118.1, 120, nil, at).p == at.p, "the hitch lost the deck")
        local function deck(q) return q and T.Locate(1, 120, 120, 20).p == q.p end
        -- (stepping off the deck's edge: kept on it while within its reach, fallen beyond)
        local edge, left = at
        for i = 1, 120 do
            local n = T.Locate(1, 138 + i * .05, 120, nil, edge)
            if not deck(n) then left = 138 + i * .05 break end
            edge = n
        end
        assert(left and left - edge.x > REACH, "the deck's edge left within its reach at " .. tostring(left))
        local landed, why = T.Locate(1, 144, 120, nil, edge)
        assert(landed and not deck(landed), "fallen off the deck, not the ground: " .. tostring(why))
        Harvest = nil
        PROVIDED.release()
        "#,
    )
    .exec()
    .unwrap();
}

#[test]
fn approach_cliff() {
    let root = checkout();
    let mut tris = harness::ground(0.0, -20.0, 204.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None);
    tris.extend(harness::ground(12.0, 204.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    tris.extend(harness::wall(204.0, -20.0, 556.0, 0.0, 12.0));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();

    let low_comp: HashSet<u32> = mesh::locate(&m, 100.0, 100.0, None)
        .into_iter()
        .map(|g| m.comp[g])
        .collect();
    let mut reach = low_comp;
    for &(a, b) in &m.comp_drops {
        if reach.contains(&a) {
            reach.insert(b);
        }
    }
    let adt = &m.adts[m.index[&(31, 31)]];
    let px = (100.0 - adt.y0) / CS;
    let pz = (300.0 - adt.x0) / CS;
    let mut best: Option<(f64, f64, f64)> = None;
    for p in 0..adt.m {
        if !reach.contains(&m.comp[p]) {
            continue;
        }
        let n = adt.count[p];
        let mut d_poly = f64::INFINITY;
        let mut bx = 0.0;
        let mut bz = 0.0;
        for j in 0..n {
            let a = adt.verts[adt.poly[p][j] as usize];
            let b = adt.verts[adt.poly[p][(j + 1) % n] as usize];
            let ax = a[0] as f64;
            let az = a[2] as f64;
            let ex = b[0] as f64 - ax;
            let ez = b[2] as f64 - az;
            let l = ex * ex + ez * ez;
            let t = if l == 0.0 {
                0.0
            } else {
                (((px - ax) * ex + (pz - az) * ez) / l).clamp(0.0, 1.0)
            };
            let cx = ax + t * ex;
            let cz = az + t * ez;
            let dd = (cx - px).hypot(cz - pz);
            if dd < d_poly {
                d_poly = dd;
                bx = cx;
                bz = cz;
            }
        }
        if best.is_none_or(|b| d_poly < b.0) {
            best = Some((d_poly, adt.x0 + bz * CS, adt.y0 + bx * CS));
        }
    }
    let (_, edge_x, edge_y) = best.expect("reachable edge not found");

    let lua = harness::game(&root, &m, true).unwrap();
    lua.globals().set("EDGE_X", edge_x).unwrap();
    lua.globals().set("EDGE_Y", edge_y).unwrap();
    lua.load(
        r#"
        local T = WC.Travel
        local function place(x, y) return { c = 1, x = x, y = y } end
        local low, high = place(100, 100), place(300, 100)
        local memo, know = {}, false
        function route(a, b, jumps)
            local j = T.Plan(a, b, function() return know end, { run = 7, swim = 4.72 }, memo, "test", jumps)
            local k = 0
            repeat local done = j.Step(function() k = k + 1 return k % 9 ~= 0 end) until done
            return j.legs
        end
        local function walk(l) return #l == 1 and l[1].kind == "walk" end
        assert(walk(route(high, low)), "directed drop")
        local hearth = { { name = "Hearthstone", c = 1, x = 180, y = 100, ready = 0, cast = 10 } }
        local walked, jumped = route(low, place(180, 100)), route(low, place(180, 100), hearth)
        assert(walk(walked) and walked.seconds > 10 and jumped[1].kind == "jump" and jumped.seconds == 10 + jumped[2].seconds
            and jumped.rival == walked.seconds, "a jump's way and its rival")
        local near = route(low, place(130, 100), hearth)
        assert(walk(near) and near.seconds < 10 and near.rival == nil, "walking the faster")
        local up = route(low, high)
        assert(#up == 2 and up[2].kind == "bearing" and not up[2].seconds and up[1].to.x < 204, "disconnected goal")
        assert(math.abs(up[1].to.x - EDGE_X) < 1e-6 and math.abs(up[1].to.y - EDGE_Y) < 1e-6, "the mapped edge not the nearest reachable point")
        assert(not route(low, { c = 99, x = 100, y = 100 }))
        local function p(x) return { x = x, y = 100, z = x < 204 and 0 or 12, c = 1, wait = 2 } end
        T.Data.nodes = { [11] = p(105), [12] = p(290) }
        T.FlightsFrom = function(n) return n == 11 and { [12] = { seconds = 5, hops = { 12 } } } or {} end
        know = true
        local fly = route(low, high)
        assert(#fly == 3 and fly[2].kind == "flight" and fly[3].to.x == high.x)
        know = false
        local tr = { stops = { p(110), p(290) } }
        tr.stops[1].nextYards, tr.stops[2].nextYards = 180, 180
        T.Data.transports = { [12] = tr }
        assert(route(low, high)[2].kind == "bearing", "a ride with no docks")
        tr.docks, tr.side = tr.stops, "test"
        local ride = route(low, high)
        assert(#ride == 3 and ride[2].kind == "ride" and ride[2].seconds == T.TransportEstimate(12, 1, 2) and ride[3].to.x == high.x)
        T.Maps[0] = T.Maps[1]
        local far = { c = 0, x = 300, y = 100 }
        assert(not route(low, far), "mapped but unreachable continent")
        tr.stops[2].c = 0
        local across = route(low, far)
        assert(#across == 3 and across[2].kind == "ride" and across[3].to.c == 0)
        local far2 = { c = 0, x = 310, y = 105 }
        local again = route(low, far2)
        local path = again[#again].path
        assert(path[#path].x == far2.x and path[#path].y == far2.y, "walk cache does not alias a different destination")
        tr.stops[2].c = 1
        tr.side = "other"
        assert(route(low, high)[2].kind == "bearing", "ineligible service")
        T.Data.nodes, T.Data.transports = {}, {}
        MAPEDGE, HIGH, LOW = up[1].to, high, low
        local plan = T.Plan
        PLANS = 0
        T.Plan = function(...) PLANS = PLANS + 1 return plan(...) end
        Maps[3000] = { name = "cliff", cont = 1, north0 = HIGH.x, west0 = HIGH.y }
        Player.north, Player.west, Player.speed = LOW.x, LOW.y, 7
        PROVIDED.aim(3000, 0, 0, "cliff")
        local function update() ARROW_FRAME:OnUpdate() RunJobs(100) ARROW_FRAME:OnUpdate() end
        local function words(t) for _, w in ipairs(Made) do if rawget(w, "text") == t then return true end end end
        update() update()
        local _, x, y = WC.Arrow.At()
        assert(math.abs(x - MAPEDGE.x) < 1e-8 and math.abs(y - MAPEDGE.y) < 1e-8 and x ~= HIGH.x, "edge needle")
        assert(words(math.floor(((x - LOW.x) ^ 2 + (y - LOW.y) ^ 2) ^ .5) .. " yd, to mapped edge"), "edge words")
        assert(ROUTES[#ROUTES].lines[2].kind == "bearing")
        Player.north, Player.west = x, y
        update() update()
        local _, xx, yy = WC.Arrow.At()
        assert(xx == HIGH.x and yy == HIGH.y)
        assert(words(math.floor(((xx - x) ^ 2 + (yy - y) ^ 2) ^ .5) .. " yd, unmapped"), "bearing words")
        local plans = PLANS
        for i = 1, 100 do Player.north = x + i * .1 Player.time = i update() end
        assert(PLANS == plans and #Jobs == 0 and ROUTES[#ROUTES].lines[1].kind == "bearing" and ROUTES[#ROUTES].lines[1].from)
        "#,
    )
    .exec()
    .unwrap();
}

#[test]
fn approach_shipped() {
    let root = checkout();
    let addon = root.join("addon");
    if !addon.join("WowCompanion_Walk1").is_dir() {
        return;
    }
    let lua = harness::shipped_mesh(&root).unwrap();
    lua.load(
        r#"
        local T = WC.Travel
        local knownSet = {}
        for _, n in ipairs({22, 23, 25, 29, 30, 38, 40, 42, 44, 48, 53, 55, 58, 61, 69, 72, 77, 79, 80, 559, 3242}) do
            knownSet[n] = true
        end
        local known = function(n) return knownSet[n] == true end
        local function finish(j) while not j.Step(function() return true end) do end return j.legs end
        -- yards a cell, a voxel; a climb (walkableClimb, 6 voxels): T.Locate's rule takes a height within it as on
        local CS, CH, CLIMB = 1600 / 3 / 1024, 0.25, 1.5
        local function located(c, x, y, z)
            local hold = {}
            while not T.Load(c, x, y, hold) do end
            return T.Locate(c, x, y, z), hold
        end
        -- the height (yards) of place at's floor under x, y: its polygon's detail mesh there
        local function floorZ(c, at, x, y)
            local _, hold = located(c, x, y)
            local A = hold[c * 4096 + at.a]
            return T.Mesh.heightAt(A, at.p, (y - A.y0) / CS, (x - A.x0) / CS) * CH
        end

        -- Silithus depression
        do
            local hold = {}
            local x,y,z,ze = -7937.2001953125,1198.4000244141,-2.1239865309709,.092267043993873
            while not T.Load(1,x,y,hold) do end
            local at = assert(T.Locate(1,x,y,z))
            assert(math.abs(floorZ(1,at,x,y)-z) <= CLIMB)
            local p = {c=1,x=x,y=y,z=z,ze=ze}
            local q = {c=1,x=x+5,y=y}
            for _,pair in ipairs({{p,q},{q,p}}) do
                local l=assert(finish(T.Plan(pair[1],pair[2],nil,{run=11.2,swim=4.72},{},"Horde")))
                local w=l[1].walk
                assert(w and w.endpoint.x==pair[2].x and w.endpoint.y==pair[2].y)
            end
        end

        for _, row in ipairs({
            {-7937.2001953125,1198.4000244141,-2.1239865309709,.092267043993873,11.199999809265,4.7222218513489},
            {-7953,1211.2000732422,-1.0195972672308,.28788402321216,6.3699998855591,3.3055553436279},
        }) do
            local x,y,z,ze,run,swim = unpack(row)
            local start = {c=1,x=x,y=y,z=z,ze=ze}
            local goal = {c=1,x=-415.94152832031,y=-4928.787109375}
            local job = T.Plan(start, goal, known, {run=run,swim=swim}, {}, "Horde")
            local legs = finish(job)
            local at = T.Locate(1,x,y,z)
            assert(at and math.abs(floorZ(1,at,x,y)-z) <= CLIMB and legs and legs[1].kind == "walk"
                and legs[#legs].to.x == goal.x and legs[#legs].to.y == goal.y, tostring(job.reason))
        end

        -- Errand 718 (Wizzik)
        do
            local cache = {}
            local x,y = -7126.2006835938,-3799.8493652344
            local start = {c=1,x=-6848.5,y=739.79998779297,z=45.184226259174,ze=.047625935793541}
            local pin = {c=1,x=x,y=y}
            local roof = {c=1,x=x,y=y,z=17.48668}
            local function plan(from,to,jumps)
                local j = T.Plan(from,to,known,{run=7,swim=4.72},cache,"Horde",jumps)
                return finish(j),j.reason
            end
            local legs,why = plan(start,pin)
            assert(legs,tostring(why))
            local last = legs[#legs]
            -- the walk ends on the floor a player stood on there (9.10, under the roof)
            local lower = assert(located(1,x,y,9.10137))
            assert(last.kind=="walk" and last.walk.endpoint.p==lower.p and last.walk.endpoint.a==lower.a)
            assert(last.to.x==x and last.to.y==y and last.seconds and not pin.a and not pin.z)
            local at,reason = T.Locate(1,x,y)
            assert(not at and reason=="floors")
            assert(not T.Arrived(legs,T.Locate(1,x,y,roof.z)))
            assert(T.Arrived(legs,T.Locate(1,x,y,9.10137)))
            local function ambiguous(...)
                local result,err = plan(...)
                assert(not result and err==T.UNKNOWN_FLOOR,tostring(err))
            end
            local function decks(...)
                local result,err = plan(...)
                local words = T.UNKNOWN_FLOOR..": lower or upper"
                if result then
                    local last = result[#result]
                    assert(last.kind=="split" and last.name==words and not T.Arrived(result,last.to),last.name)
                else assert(err==words,tostring(err)) end
            end
            decks(roof,pin)
            decks(start,pin,{roof})
            ambiguous(start,{c=1,x=x,y=y,surfaces={}})
            assert(plan(start,pin))
        end

        -- Durotar approaches + mounted Orgrimmar
        for _, row in ipairs({
            {-200.91667846682867, -4648.549691894563, false},
            {-415.9416710205405, -4928.787172485385, false},
            {1656.9699707031, -4425.3837890625, true},
        }) do
            local x, y, org = unpack(row)
            local origin = {c=1, x = org and -6815.1000976562 or -6830, y = org and 813 or 746.63}
            local speed = {run = org and 11.199999809265 or 7, swim = 4.7222218513489}
            local goal = {c=1, x=x, y=y}
            local function plan() return T.Plan(origin, goal, known, speed, {}, "Horde") end
            -- the mailbox plaza's floor (measured 18)
            local plaza = org and assert(located(1, x, y, 18))
            if org then
                local bare = finish(plan())
                local e = bare and bare[#bare].walk.endpoint
                assert(e and e.a == plaza.a and e.p == plaza.p and bare.drops == 0)
                goal.surfaces = {{c=1, x=x, y=y, z=18, ze=0.1}}
            end
            local legs = finish(plan())
            local endLeg = legs[#legs]
            if org then assert(endLeg.walk.endpoint.a == plaza.a and endLeg.walk.endpoint.p == plaza.p) end
            assert(endLeg.to.x == x and endLeg.to.y == y)
            if org then
                assert(#legs == 3 and legs[1].kind == "walk" and legs[2].kind == "flight" and legs[3].kind == "walk" and legs[2].node == 23)
            else
                assert(endLeg.kind == "walk" or endLeg.kind == "bearing")
            end
        end

        -- Errand 808's crossing
        do
            local speed = {run=11.199999809265, swim=4.7222218513489}
            local job = T.Plan({c=1, x=1650.4, y=-4417, z=19}, {c=0, x=-14270.037, y=491.515}, known, speed, {}, "Horde")
            local legs = finish(job)
            assert(legs and legs[1].kind == "walk" and legs[#legs].to.x == -14270.037 and legs[#legs].to.y == 491.515)
            local has_ride = false
            for _, l in ipairs(legs) do if l.kind == "ride" then has_ride = true end end
            assert(has_ride)
        end

        -- Auction house floor -> errand 989
        do
            local x, y = 1670.7000732422, -4436.8999023438
            local held = {}
            while not T.Load(1, x, y, held) do end
            local at = T.Locate(1, x, y, 18.5)
            assert(at and math.abs(floorZ(1, at, x, y) - 18.5) <= CLIMB, "no floor at 18.5 there")
            local job = T.Plan({ c = 1, x = x, y = y, a = at.a, p = at.p, dataset = at.dataset }, { c = 1, x = -415.94, y = -4928.79 }, known,
                { run = 7, swim = 4.72 }, {}, "Horde")
            while not job.Step(function() return true end) do end
            local l = job.legs and job.legs[1]
            assert(l and l.walk and T.Steer(l.walk, at, x, y, 1), "not steered from auction house floor")
        end

        -- Orgrimmar gate deck walked into its parapet
        do
            local x, y = 1444.8, -4420
            local held = {}
            while not T.Load(1, x, y, held) do end
            local at = T.Locate(1, x, y, 25.2)
            local under = T.Locate(1, x, y, 12.980924425137)
            assert(at and under and at.p ~= under.p and math.abs(floorZ(1, at, x, y) - 25.2) <= CLIMB
                and floorZ(1, under, x, y) < floorZ(1, at, x, y), "no deck over the ground there")
            for i = 1, 304 do
                local w = y - i * .05
                at = T.Locate(1, x, w, nil, at)
                assert(at, "lost at " .. w)
                local deck = T.Locate(1, x, w, 25.2)
                assert(deck and at.p == deck.p, "left the verified deck at " .. w)
            end
        end
        "#,
    )
    .exec()
    .unwrap();
}

/// A body beside the mesh within its reach (mesh::REACH, the furthest the bake leaves a body standing on walkable
/// ground from it) stands on it at its point nearest, the yards between its gap; further out it is off the mesh, at
/// the map's walkable point nearest it, and still planned from (the player's rule, 2026-12-16: from the nearest
/// walkable spot): 2 yd into a hole past the mapped edge, the way's first leg is the straight line from the body to
/// that point, its yards run.
#[test]
fn approach_within_reach() {
    let root = checkout();
    let mut hole = |x: f64, y: f64| (100.0..120.0).contains(&x) && (100.0..120.0).contains(&y);
    let tris = harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut hole));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = harness::game(&root, &m, false).unwrap();
    lua.load(format!(
        r#"
        local T, REACH = WC.Travel, {reach:?}
        local hold = {{}}
        local function at(x, y) while not T.Load(1, x, y, hold) do end return T.Locate(1, x, y, 0) end
        -- along y = 110 from the ground (80) into the hole (its quads 92 to 124): the last point within the reach
        local lo, hi = 80, 100
        assert(at(lo, 110) and not at(lo, 110).gap and at(hi, 110).gap > REACH)
        for _ = 1, 60 do
            local mid = (lo + hi) / 2
            if (at(mid, 110).gap or 0) <= REACH then lo = mid else hi = mid end
        end
        local edge = at(lo, 110)
        assert(edge.gap and math.abs(REACH - edge.gap) < 1e-9, "the reach is REACH: " .. tostring(edge.gap))
        local d = math.sqrt((lo - edge.x) ^ 2 + (110 - edge.y) ^ 2)
        local near = at(edge.x + (lo - edge.x) * .01 / d, edge.y + (110 - edge.y) * .01 / d)
        assert(near.a == edge.a and near.p == edge.p and math.abs(near.gap - .01) < 1e-9, "0.01 yd beside the mesh")
        -- 2 yd off the mesh: its nearest walkable point, the way from the body through it
        local bx, by = edge.x + (lo - edge.x) * 2 / d, edge.y + (110 - edge.y) * 2 / d
        local off = assert(at(bx, by), "2 yd off the mesh is nowhere")
        assert(math.abs(off.gap - 2) < 1e-9 and off.a == edge.a and off.p == edge.p, "2 yd off: " .. tostring(off.gap))
        local function plan(x, y)
            local j = T.Plan({{c=1,x=x,y=y,z=0,a=off.a,p=off.p,dataset=off.dataset}},
                {{c=1,x=150,y=150,z=0}}, nil, {{run=7,swim=4.72}}, {{}}, "Horde")
            while not j.Step(function() return true end) do end
            assert(j.legs and j.legs[1].kind == "walk", tostring(j.reason))
            return j.legs
        end
        local legs = plan(bx, by)
        local path = legs[1].path
        assert(path[1].x == bx and path[1].y == by and path[2].x == off.x and path[2].y == off.y,
            "the first leg is not the body's straight line to the mesh's point nearest")
        assert(math.abs(legs.seconds - plan(off.x, off.y).seconds - 2 / 7) < 1e-9, "the 2 yd are run")
        "#,
        reach = mesh::REACH
    ))
    .exec()
    .unwrap();
}
