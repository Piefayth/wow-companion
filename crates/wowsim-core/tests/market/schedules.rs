use super::{
    game::{Game, read},
    random::Random,
};
use std::fmt::Write;
fn models() -> Game {
    let mut g = Game::new();
    g.run("WC={}");
    g.files("_Market", "ReadModel PurchaseModel PostModel");
    let queue = read("addon/WowCompanion_Market/HouseQueue.lua");
    g.run(&format!(
        "function queue() Market={{}} (function(...)\n{queue}\nend)('Market',Market) end"
    ));
    g.run(concat!(
        "function reader() queue()\n",
        include_str!("read_game.lua"),
        "\nend\nfunction seller() queue()\n",
        include_str!("post_game.lua"),
        "\nend\nfunction buyer()\n",
        include_str!("purchase_game.lua"),
        "\nqueue()\n",
        include_str!("purchase_setup.lua"),
        "\nend"
    ));
    g.fixture("invariants");
    g
}
#[test]
fn post_schedules() {
    let mut g = models();
    let mut r = Random::new(71346);
    let events = [
        "AUCTION_HOUSE_AUCTION_CREATED",
        "AUCTION_HOUSE_POST_WARNING",
        "AUCTION_HOUSE_POST_ERROR",
        "AUCTION_HOUSE_SHOW_ERROR",
        "AUCTION_MULTISELL_START",
        "AUCTION_MULTISELL_UPDATE",
        "AUCTION_MULTISELL_FAILURE",
        "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
        "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
        "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
        "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED",
        "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
        "AUCTION_HOUSE_CLOSED",
    ];
    for _ in 0..400 {
        let mut code = format!("S=seller() S.set('status',{}) ready=true\n", r.int(1, 2));
        for _ in 0..r.int(1, 60) {
            match r.below(13) {
                k @ 0..=2 => writeln!(
                    code,
                    "press({})",
                    if k == 2 { r.pick(&[5, 301]) } else { 20 }
                ),
                3..=5 => {
                    let e = r.pick(&events);
                    if e == "AUCTION_MULTISELL_UPDATE" {
                        let n = r.int(1, 3);
                        writeln!(code, "event('{e}',{},{n})", r.int(1, n))
                    } else {
                        writeln!(
                            code,
                            "event('{e}',{})",
                            r.int(
                                1,
                                if e == "AUCTION_MULTISELL_START" {
                                    3
                                } else {
                                    1000000
                                }
                            )
                        )
                    }
                }
                6 => writeln!(code, "ready={} S.set('ready',ready)", r.unit() < 0.7),
                7 => writeln!(code, "S.set('status',{})", r.below(3)),
                8 => writeln!(code, "S.set('fresh',{})", r.unit() < 0.8),
                9 => writeln!(code, "S.set('needs',{})", r.unit() < 0.3),
                10 => writeln!(code, "closed()"),
                11 => writeln!(code, "S.set('busy',{})", r.unit() < 0.3),
                _ => writeln!(code, "S.set('looking',{})", r.unit() < 0.3),
            }
            .unwrap();
            writeln!(code, "S.tick({})", r.int(0, 30)).unwrap()
        }
        code.push_str("post_history()");
        g.run(&code)
    }
}
#[test]
fn purchase_schedules() {
    let mut g = models();
    let mut r = Random::new(71346);
    for _ in 0..300 {
        let mut code = format!(
            "buyer() GOLD={} COMMODITY={}\n",
            r.pick(&[100, 5000, 100000]),
            r.unit() < 0.7
        );
        for _ in 0..r.int(1, 25) {
            writeln!(
                code,
                "CLOCK=CLOCK+{} HELD={}",
                r.pick(&[0, 1, 6]),
                r.pick(&[0, 5, 10])
            )
            .unwrap();
            match r.below(13) {
                0 => writeln!(
                    code,
                    "buy({}, {}, {}, {})",
                    r.pick(&[5, 10]),
                    r.pick(&["nil", "100", "1000"]),
                    r.pick(&["nil", "900", "200000"]),
                    r.unit() < 0.6
                ),
                1 => writeln!(
                    code,
                    "listing({}, {},false)",
                    r.pick(&[501, 502]),
                    r.pick(&[900, 9500])
                ),
                2 => writeln!(code, "M.Cancel('test')"),
                3 => writeln!(code, "M.Tick()"),
                4 => writeln!(
                    code,
                    "M.Event('COMMODITY_PRICE_UPDATED',{},{})",
                    r.pick(&[90, 180, 4000, 4234]),
                    r.pick(&[450, 900, 20000])
                ),
                5 => writeln!(
                    code,
                    "M.Event('{}')",
                    r.pick(&[
                        "COMMODITY_PURCHASE_SUCCEEDED",
                        "COMMODITY_PURCHASE_FAILED",
                        "COMMODITY_PRICE_UNAVAILABLE"
                    ])
                ),
                6 => writeln!(
                    code,
                    "M.Event('AUCTION_HOUSE_PURCHASE_COMPLETED',{})",
                    r.pick(&[501, 502, 77, 999])
                ),
                7 => writeln!(code, "M.Event('BID_ADDED')"),
                8 => writeln!(
                    code,
                    "M.Event('{}',3)",
                    r.pick(&["AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED"])
                ),
                9 => writeln!(code, "BUSY={}", r.unit() < 0.5),
                10 => writeln!(
                    code,
                    "listing({}, {},true)",
                    r.pick(&[501, 502]),
                    r.pick(&[400, 900])
                ),
                11 => writeln!(code, "READY={}", r.unit() < 0.7),
                _ => writeln!(code, "closed_buy()"),
            }
            .unwrap();
            code.push_str("purchases()\n");
        }
        g.run(&code)
    }
}
#[test]
fn read_schedules() {
    let mut g = models();
    let mut r = Random::new(71346);
    let ids = [2672, 2318, 4306];
    for _ in 0..300 {
        g.run("S=reader()");
        for id in ids {
            g.run(&format!(
                "S.commodity({id},{{{{{},3}}}},{})",
                50 + id % 7,
                r.unit() < 0.6
            ))
        }
        for _ in 0..r.int(1, 80) {
            let command=match r.below(12){
 0|1=>format!("S.look({})",r.pick(&ids)),
 2=>{let mut pool=ids.to_vec();let sample=(0..r.int(1,3)).map(|_|pool.swap_remove(r.below(pool.len() as u32) as usize).to_string()).collect::<Vec<_>>().join(",");format!("S.read({{{sample}}},function() end)")},
 3=>"S.m.Browse({words='x'})".into(),
 4..=6=>{
 let e=r.pick(&["COMMODITY_SEARCH_RESULTS_UPDATED","COMMODITY_SEARCH_RESULTS_ADDED","AUCTION_HOUSE_BROWSE_RESULTS_UPDATED","AUCTION_HOUSE_BROWSE_FAILURE"]);
 let target=if g.eval("return S.out()~=nil and S.out().look~=nil")==true && r.unit()<0.8{"S.out().look".into()}else{r.pick(&ids).to_string()};
 format!("S.answer('{e}',{target})")
 }
 7=>if r.unit()<0.5{"S.set('ready',true) S.event('AUCTION_HOUSE_THROTTLED_SYSTEM_READY')"}else{"S.set('ready',false)"}.into(),
 8|9=>format!("S.tick({})",r.pick(&[0.5,2.,6.,12.])),
 10=>"S.event('AUCTION_HOUSE_CLOSED') S.set('house',nil) ended(true) S.set('house','Horde') S.event('AUCTION_HOUSE_SHOW')".into(),
 _=>format!("S.m.Stale({})",r.pick(&ids))
 };
            g.run(&(command + " ended(false)"))
        }
        g.run("S.set('ready',false) local dt=WC.ReadModel.WAIT+WC.ReadModel.ANSWER+1 S.tick(dt) S.tick(dt) ended(true)")
    }
}

#[test]
fn post() {
    models().fixture("post")
}
#[test]
fn purchase() {
    let mut g = models();
    g.run("buyer()");
    g.fixture("bids");
    g.fixture("purchase")
}
#[test]
fn reads() {
    models().fixture("reads")
}

#[test]
fn market_price() {
    let mut g = Game::new();
    g.fixture("prices");
    g.run("WC.Trade={}");
    g.files("_Market", "Market Price");
    g.run("function link(item,bonus) return '|cff1eff00|Hitem:'..item..string.rep(':',12)..#bonus..(#bonus>0 and ':'..table.concat(bonus,':') or '')..'|h[x]|h|r' end
 function check(id,bonus,price,kind,suffix)
 local l=link(id,bonus)
 want(l,providers.price.auction(l),price)
 want(l,providers.price.kind(l),kind)
 want(l,WC.Market.Bonuses(l),suffix)
 end");
    let mut r = Random::new(71346);
    for _ in 0..300 {
        let mut setup = "CLASS={} local items,normals={},{}\n".to_string();
        let mut checks = String::new();
        for id in 1..=6 {
            let mut versions = vec![vec![]];
            let gear = r.unit() < 0.5;
            if gear {
                writeln!(setup, "CLASS[{id}]={}", r.pick(&[2, 4])).unwrap();
                versions.push(vec![r.int(1, 900)]);
                versions.push(vec![r.int(1, 900), r.int(1, 900)]);
            }
            let mut rows = vec![];
            let mut prices = vec![];
            for _ in 0..r.int(0, 6) {
                let v = r.below(versions.len() as u32) as usize;
                let quantity = r.int(1, 20);
                let each = r.int(1, 50000);
                let mut row = format!("{quantity},{},{}", quantity * each, r.int(1, 4));
                if v > 0 {
                    row.push(',');
                    row.push_str(
                        &versions[v]
                            .iter()
                            .map(u32::to_string)
                            .collect::<Vec<_>>()
                            .join(":"),
                    )
                }
                rows.push(row);
                prices.push((v, each))
            }
            if !rows.is_empty() {
                writeln!(setup, "items[{id}]='{}'", rows.join(";")).unwrap()
            }
            let normal = (r.unit() < 0.6).then(|| r.int(1, 60000));
            if let Some(p) = normal {
                writeln!(setup, "normals[{id}]={p}").unwrap()
            }
            let literal = |v: Option<u32>| v.map_or("nil".into(), |p| p.to_string());
            writeln!(
                checks,
                "want('auction {id}',providers.price.auction({id}),{})",
                literal(prices.iter().map(|(_, p)| *p).min().or(normal))
            )
            .unwrap();
            for (index, v) in versions.iter().enumerate() {
                let price = prices
                    .iter()
                    .filter(|(k, _)| !gear || *k == index)
                    .map(|(_, p)| *p)
                    .min()
                    .or(if index == 0 { normal } else { None });
                let list = v.iter().map(u32::to_string).collect::<Vec<_>>();
                let bonus = list.join(":");
                let kind = if index == 0 {
                    id.to_string()
                } else {
                    format!("{id}:{bonus}")
                };
                let suffix = if index == 0 {
                    "nil".into()
                } else {
                    format!("'{bonus}'")
                };
                writeln!(
                    checks,
                    "check({id},{{{}}},{},'{kind}',{suffix})",
                    list.join(","),
                    literal(price)
                )
                .unwrap();
            }
        }
        setup.push_str("WC.Market.Latest=function() return {taken=1,items=items} end WC.Market.Evidence=function(_,id) if normals[id] then return {normal=normals[id]} end end\n");
        g.run(&(setup + &checks))
    }
    g.fixture("valuation")
}
