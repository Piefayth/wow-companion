use super::Game;
fn scan(log: bool) -> Game {
    let mut g = Game::ui();
    g.fixture("scan_game");
    if log {
        g.fixture("throttle")
    }
    g.run("Market={}");
    g.files("_Market", "HouseLog HouseQueue Market");
    g.fixture("scan_setup");
    g
}
#[test]
fn market_scan() {
    let mut g = scan(false);
    g.files("_Market", "Price");
    g.fixture("market_scan")
}
#[test]
fn houselog() {
    scan(true).fixture("houselog");
    let mut g = scan(true);
    g.reload("Market");
    g.run(
        r#"local queue = Market.queue
        FIRE("AUCTION_HOUSE_SHOW")
        LIST = {{7, 1, 100}}
        assert(WC.Market.Scan() and queue.Out("scan"))"#,
    );
    g.reload("HouseLog");
    g.reload("Market");
    g.run(r#"local queue = Market.queue
        assert(WC.Market.ScanState().state == "requested")
        FIRE("REPLICATE_ITEM_LIST_UPDATE")
        while #TIMERS > 0 do table.remove(TIMERS, 1)() end
        assert(not queue.Out("scan") and WC.Market.Latest("Horde").n == 1)
        FIRE("AUCTION_HOUSE_CLOSED")
        assert(WowCompanionMarketDB.houseLog[1].sends:find("answer: REPLICATE_ITEM_LIST_UPDATE", 1, true))"#)
}
fn trade() -> Game {
    let mut g = Game::new();
    g.fixture("trade_game");
    g.presses();
    g.fixture("agent");
    g.files(
        "_Market",
        "HouseQueue ReadModel PostModel PurchaseModel Trade",
    );
    g
}
fn purchase() -> Game {
    let mut g = Game::new();
    g.run("WC={}");
    g.fixture("purchase_game");
    g.run("Market={}");
    g.files("_Market", "HouseQueue PurchaseModel");
    g.fixture("purchase_setup");
    g.files("_Market", "PostModel");
    g.result("post_game", "seller");
    g
}
fn reader() -> Game {
    let mut g = Game::new();
    g.run("WC={} Market={}");
    g.files("_Market", "HouseQueue ReadModel");
    g.result("read_game", "S");
    g
}
#[test]
fn auction_safety() {
    for case in [
        "held book",
        "player browse",
        "quote between presses",
        "silence",
        "no dispatch",
        "item load",
        "prepare throws",
        "unavailable item",
        "failed preparation during a hold",
        "key info throws",
        "loading throws",
        "combat continuation",
        "combat delivery",
        "continuation turn",
        "single flight",
        "sparse input",
    ] {
        let mut g = trade();
        g.run(&format!("scenario={case:?}"));
        g.fixture("admission")
    }
    for case in 1..=11 {
        let mut g = trade();
        g.run(&format!("scenario={case} outcome='unlisted'"));
        g.fixture("trade")
    }
    for outcome in ["sold", "cancelled", "expired"] {
        let mut g = trade();
        g.run(&format!("scenario=4 outcome={outcome:?}"));
        g.fixture("trade")
    }
    for case in [1, 3, 4, 5, 6] {
        let mut g = purchase();
        g.run(&format!("scenario={case}"));
        g.fixture("orders")
    }
    for change in [
        "OPEN=false",
        "GOLD=99",
        "HELD=0",
        "M.Pending().n=1",
        "M.Cancel('withdraw')",
        "READY=true M.Cancel('withdraw')",
    ] {
        let mut g = purchase();
        g.run(&format!("scenario=2 function change() {change} end"));
        g.fixture("orders")
    }
    reader().fixture("read_safety");
    reader().fixture("agent_reads")
}
#[test]
fn harvest_mode() {
    let mut g = Game::new();
    g.fixture("mode");
    g.run(&super::game::read("addon/Harvest/Mode.lua"));
    g.fixture("mode_check")
}
