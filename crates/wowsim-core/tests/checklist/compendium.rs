use super::*;

fn db2(build: &str, name: &str) -> impl Iterator<Item = std::collections::HashMap<String, String>> {
    let dir = wowsim_core::installation::gamedata(build).unwrap();
    wowsim_core::installation::table(&dir, name)
        .unwrap()
        .map(Result::unwrap)
}

fn planted() -> PooledGame {
    PooledGame::take(Preset::Planted)
}
fn claimed() -> PooledGame {
    PooledGame::take(Preset::Claimed)
}
fn empty() -> PooledGame {
    PooledGame::take(Preset::Empty)
}
fn headless(input: Input) -> PooledGame {
    match input {
        Input::Planted => PooledGame::take(Preset::HeadlessPlanted),
        Input::Checkpoint => PooledGame::take(Preset::Blank),
        _ => unreachable!("unexpected headless preset"),
    }
}
fn blank() -> PooledGame {
    PooledGame::take(Preset::Blank)
}
fn closed(count: usize, packs: bool) -> Game {
    let mut g = Game::journal_world(&Input::Planted, "");
    g.exec(&format!(r#"local h=chunks[1]:match("^[^\n]+") for i=1,{count} do chunks[#chunks+1]=h end HarvestDB.seq=#chunks"#));
    if packs {
        g.packs()
    } else {
        g.claims()
    }
    g.checklist();
    g.window();
    if !packs {
        g.reindex()
    }
    g
}
fn with_load(before: &str, claims: bool) -> Game {
    let mut g = Game::journal_world(&Input::Planted, before);
    if claims {
        g.claims()
    }
    g.checklist();
    g.window();
    if claims {
        g.reindex()
    }
    g
}
#[test]
fn chart_mouse() {
    planted().fixture("compendium/chart_mouse");
}
#[test]
fn mouse_commands() {
    claimed().fixture("compendium/mouse_commands");
}
#[test]
fn mouse_map() {
    planted().fixture("compendium/mouse_map");
}
#[test]
fn pad_read() {
    planted().fixture("compendium/pad_read");
}
#[test]
fn passive_facts() {
    claimed().fixture("compendium/passive_facts");
}
#[test]
fn row_input() {
    planted().fixture("compendium/row_input");
}
#[test]
fn wave3() {
    claimed().fixture("compendium/wave3");
}
#[test]
fn cold_catalogue() {
    closed(50, false).fixture("compendium/cold_catalogue");
}
#[test]
fn foundations() {
    claimed().fixture("compendium/foundations");
}
#[test]
fn layout() {
    claimed().fixture("compendium/layout");
}
#[test]
fn pin_pool() {
    claimed().fixture("compendium/pin_pool");
}
#[test]
fn cold_zone() {
    claimed().fixture("compendium/cold_zone");
}
#[test]
fn publications() {
    blank().fixture("compendium/publications");
}
#[test]
fn zone_rows_settle() {
    headless(Input::Planted).fixture("compendium/zone_rows_settle");
}
#[test]
fn projection_survives_gc() {
    blank().fixture("compendium/projection_survives_gc");
}
#[test]
fn models() {
    headless(Input::Planted).fixture("compendium/models");
}
#[test]
fn tab_caches() {
    blank().fixture("compendium/tab_caches");
}
#[test]
fn tab_keys() {
    let mut g = blank();
    g.set(
        "BLM_SRC",
        &json!(addon("Harvest_Checklist/BookListModel.lua")),
    );
    g.fixture("compendium/tab_keys");
}
#[test]
fn partial_coverage() {
    blank().fixture("compendium/partial_coverage");
}
#[test]
fn page_wait() {
    blank().fixture("compendium/page_wait");
}
#[test]
fn zone_prewarm() {
    let mut g = Game::journal_world(&Input::Planted, "");
    g.claims();
    g.checklist();
    g.reindex();
    g.fixture("compendium/zone_prewarm");
}
#[test]
fn claim_retry() {
    empty().fixture("compendium/claim_retry");
}
#[test]
fn find_input() {
    for mouse in [false, true] {
        for keyboard in ["", include_str!("compendium/keyboard.lua")] {
            let mut g = with_load(keyboard, true);
            g.set("MOUSE", &json!(mouse));
            g.fixture("compendium/find_input");
        }
    }
}
#[test]
fn pad_sections() {
    for height in [300, 100, 200] {
        let mut g = planted();
        g.set("HEIGHT", &json!(height));
        g.fixture("compendium/pad_sections");
    }
}
#[test]
fn trail() {
    let mut g = claimed();
    g.exec("ZONE_NAME=HarvestChecklist.BookFormat.zoneName(MAP)");
    assert_eq!(g.eval(include_str!("compendium/trail.lua")), json!({}));
}
#[test]
fn quotes() {
    let mut g = with_load(include_str!("compendium/quotes_load.lua"), false);
    g.fixture("compendium/quotes_setup");
    let base = g.0.snapshot();
    for (mouse, width) in [(false, 360), (true, 360), (false, 560), (true, 760)] {
        g.0.restore(&base);
        g.set("MOUSE", &json!(mouse));
        g.set("WIDTH", &json!(width));
        g.fixture("compendium/quotes");
    }
    g.0.restore(&base);
    let pages = addon("WowCompanion/Pages.lua");
    let links = Regex::new(r"(?ms)^function Pages\.Opens\(.*?^function Pages\.Open\(.*?^end$")
        .unwrap()
        .find(&pages)
        .unwrap();
    g.exec(&format!("local Pages={{}} local K={{destinations={{}}}}\n{}\n WC.Pages.Opens, WC.Pages.CanOpen, WC.Pages.Open = Pages.Opens, Pages.CanOpen, Pages.Open",links.as_str()));
    g.fixture("compendium/quote_links");
    g.exec("assert(AWAY=='',AWAY) assert(HERE:find('price:now>buy:101',1,true) and not HERE:find('nothing'),HERE)");
}
#[test]
fn recent() {
    let mut g = planted();
    g.files("WowCompanion", "Pages");
    g.files("Harvest_Checklist", "Provide");
    g.fixture("compendium/recent_setup");
    g.exec(&format!(
        "(function(...)\n{}\nend)('Keyboard',KB)",
        addon("SimpleController_Keyboard/ChatLinks.lua")
    ));
    g.files("WowCompanion", "Providers/ChatLinks");
    g.fixture("compendium/recent");
    g.fixture("compendium/recent_zone");
}
#[test]
fn spells() {
    let mut g = claimed();
    g.fixture("compendium/spell_recent");
    g.files("Harvest_Checklist", "SpellRecent");
    g.toc("Compendium_Spells");
    g.exec("useClock() WORK_INSTRUCTIONS=debug.instructions");
    g.fixture("compendium/spell_work");
    g.fixture("compendium/spells");
}
mod journal;
mod maps;
mod packs;
mod providers;

fn pack_world(seed: u32) -> Game {
    let mut g = Game::journal_world(&Input::Journal(json!([]), seed), "");
    g.packs();
    g.checklist();
    g.window();
    g
}
fn world(seed: u32, chunks: &[Value]) -> Game {
    let mut g = Game::setup(Input::Journal(json!(chunks), seed), true);
    g.fixture("boot");
    g.fixture("literal");
    g.exec("HarvestDB.install='A'");
    g
}
mod offline;

impl Game {
    fn seed(&mut self, seed: u32) {
        use wowsim_core::lua_ffi::*;
        unsafe extern "C-unwind" fn draw(l: *mut lua_State) -> i32 {
            // The closure owns one generator, with no pointers into Rust's stack.
            unsafe {
                let rng = &mut *lua_touserdata(l, lua_upvalueindex(1)).cast::<Random>();
                let n = lua_gettop(l);
                let v = if n == 0 {
                    rng.unit()
                } else {
                    let lo = if n == 1 { 1 } else { lua_tointeger(l, 1) };
                    let hi = lua_tointeger(l, n);
                    lo as f64 + rng.below((hi - lo + 1) as u32) as f64
                };
                lua_pushnumber(l, v);
            }
            1
        }
        // Lua userdata provides aligned storage and Random needs no destructor.
        unsafe {
            let l = self.0.raw_state();
            lua_newuserdata(l, size_of::<Random>())
                .cast::<Random>()
                .write(Random::new(seed));
            lua_pushcclosure(l, draw, 1);
            lua_setfield(l, LUA_GLOBALSINDEX, c"draw".as_ptr());
        }
        self.exec("math.random=draw")
    }
}
#[test]
fn city_walk() {
    for (seed, minutes) in [(1, 30), (7, 15), (11, 30)] {
        let mut g = properties::rules();
        g.seed(seed);
        g.set("minutes", &json!(minutes));
        g.fixture("compendium/offline/noise");
        g.fixture("compendium/city");
    }
}
fn book() -> Game {
    let mut g = properties::rules();
    g.seed(71346);
    g.files("Harvest_Checklist", "Book Find");
    g
}
#[test]
fn book_fold() {
    let mut g = book();
    g.set("dialogs", &json!(WHAT));
    g.set("units", &json!(addon("Harvest/Units.lua")));
    g.fixture("compendium/book");
    g.fixture("compendium/geometry");
    g.fixture("compendium/fold");
    let mut rng = Random::new(71346);
    g.set(
        "sample",
        &Value::Array(
            (0..2000)
                .map(|_| book_record(&mut rng, &[100, 101], &[500]))
                .collect(),
        ),
    );
    g.exec("check_schema(sample)");
    let mut rng = Random::new(71346);
    for run in 1..=300 {
        let mut sample = |start: u32, end: u32, max: u32| {
            let mut ids: Vec<_> = (start..end).collect();
            (0..rng.int(1, max))
                .map(|_| ids.swap_remove(rng.below(ids.len() as u32) as usize))
                .collect::<Vec<_>>()
        };
        let npcs = sample(100, 140, 6);
        let objects = sample(500, 520, 4);
        let mut t = 1000;
        let records = (0..rng.below(61))
            .map(|_| {
                t += rng.int(1, 50);
                json!([book_record(&mut rng, &npcs, &objects), t])
            })
            .collect();
        g.set("sample", &Value::Array(records));
        g.exec(&format!("check_fold(sample) geometry({run})"));
    }
}
#[test]
fn find() {
    book().fixture("compendium/find")
}
#[test]
fn claims() {
    let mut g = Game::setup(Input::Packs, false);
    g.seed(71346);
    g.fixture("rules");
    g.fixture("compendium/claims")
}
fn book_record(r: &mut Random, npcs: &[u32], objects: &[u32]) -> Value {
    let m = r.pick(&[1411, 1454]);
    let n = r.pick(npcs);
    let o = r.pick(objects);
    let x = (r.unit() * 1e6).round() / 1000.;
    let y = (r.unit() * 1e6).round() / 1000.;
    let p = r.unit();
    let mut rec = if p < 0.12 {
        json!({"kind":"edge","edge":r.pick(&["in","out","near"]),"npc":n,"life":r.int(1,4),"ms":5})
    } else if p < 0.18 {
        json!({"kind":"object","src":"object","id":o})
    } else if p < 0.28 {
        let src = r.pick(&["npc", "npc", "object"]);
        let id = if src == "npc" { n } else { o };
        if p >= 0.26 {
            let icons = [
                132050, 132051, 132052, 132054, 132057, 132058, 132060, 132053,
            ];
            let rows=(0..r.below(4)).map(|_|json!({"option":r.int(1,99999),"icon":r.pick(&icons),"override":(r.unit()<0.3).then(||r.pick(&icons))})).collect::<Vec<_>>();
            return json!({"kind":"gossip","src":src,"id":id,"rows":(r.unit()>=0.1).then_some(rows)});
        }
        json!({"kind":"dialog","src":src,"id":id,"what":r.pick(&WHAT)})
    } else if p < 0.3 {
        json!({"kind":"loot","window":r.pick(&["herb","mine","chest","fish"]),"src":"object","id":o,"items":{r.pick(&["2447","765","2770"]):r.int(1,3)}})
    } else if p < 0.32 {
        let items = match r.below(4) {
            0 => json!({"2447":1}),
            3 => Value::Null,
            _ => json!({}),
        };
        json!({"kind":"loot","window":"kill","src":"npc","id":n,"items":items,"copper":r.pick(&[0,0,12])})
    } else if p < 0.34 {
        json!({"kind":"unit","via":r.pick(&["plate","soft"]),"npc":n,"level":r.pick(&[None,Some(5),Some(9),Some(12)]),"class":r.pick(&["normal","elite","rare"]),"reaction":r.int(1,8),"them":r.int(1,8),"attack":r.unit()<0.4})
    } else {
        let mut rec = r.record(m, n, o);
        if rec["kind"] == "trainer" && r.unit() < 0.7 {
            rec["type"] = json!(r.pick(&[0, 2, 3]))
        }
        if matches!(rec["kind"].as_str(), Some("vendor" | "trainer" | "offer")) && r.unit() < 0.15 {
            rec["rows"] = Value::Null
        }
        return rec;
    };
    rec["map"] = json!(m);
    rec["x"] = json!(x);
    rec["y"] = json!(y);
    rec
}
const WHAT: [&str; 9] = [
    "merchant", "gossip", "quest", "banker", "taxiNode", "binder", "text", "mailInfo", "trainer",
];

#[test]
fn dev_load_mid_read() {
    let mut g = closed(3, false);
    g.exec(r#"C, W = HarvestChecklist, WowCompanionCompendium
BOOKPAGE:Show()
local clock = debugprofilestop
debugprofilestop = function() CLOCK=CLOCK+WC.SLICE/4 return CLOCK end
TICK(0.05)
debugprofilestop = clock
assert(C.LoadLog.read and not C.Ready(), "expected a suspended journal read")
reader = C.LoadLog.read
harvest = HARVEST_ON
C.BookFormat.SERVICE.testService = "From a provider"
function snapshot()
    local u, nav, fx = W.BookUI, W.BookNav, C.BookIndex
    local done, total = C.ReadProgress()
    return {frames=#FRAMES, tabs=#TABS, done=done, total=total, ready=C.Ready() or false,
            list=W.BookList, preview=W.BookPreview, header=u.header, dock=u.dock, slots=W.BookList.slots(), cross=u.cross,
            facts=C.Facts(), book=C.BookStore.book, page=nav:Top(), rows=W.BookList.items(), scroll=W.BookList.scroll(), editor=u.editor.box,
            claims=fx.claims, generation=C.Claims.Generation(), index=fx.ix, solves=C.BookStore.solves, draws=W.BookUI.draws, readers=#C.BookStore.loading.R,
            unpack(C.BookStore.loading.R)}
end
function check(before, name)
    local after = snapshot()
    after.chartClick = W.BookPreview.chartHouse():GetScript("OnClick")
    assert(harvest == HARVEST_ON and reader == C.LoadLog.read, name .. " restarted the journal")
    assert(C.BookFormat.SERVICE.testService == "From a provider")
    for k, v in pairs(before) do assert(v == after[k], name .. " changed " .. k) end
end"#);
    for ready in [false, true] {
        if ready {
            g.exec(
                r#"for i = 1, 4000 do
            TICK(0.05)
            if C.LoadLog.read.ended then break end
        end
        assert(C.Ready() and reader.ended and C.BookStore.book.npcs[8])
        W.OpenFrom(nil, "npc:8")
        assert(W.BookNav:Top().place.key == "npc:8")"#,
            );
        }
        for dir in ["Harvest_Checklist", "WowCompanion_Compendium"] {
            let toc = addon(&format!("{dir}/{dir}.toc"));
            let files = toc.lines().filter_map(|s| s.trim().strip_suffix(".lua"));
            let mut book = false;
            for name in files {
                if dir == "Harvest_Checklist" {
                    if name == "BookFormat" {
                        book = true;
                    }
                    if name == "Provide" {
                        break;
                    }
                    if !book && !matches!(name, "Checklist" | "Places" | "Creatures" | "Claims") {
                        continue;
                    }
                } else if name == "MapOverlays" {
                    continue;
                }
                g.exec("before=snapshot()");
                if name == "BookTab" {
                    g.exec("before.chartClick=W.BookPreview.chartHouse():GetScript('OnClick')");
                }
                g.files(dir, name);
                g.exec(&format!("check(before,'{name}')"));
            }
        }
    }
    g.exec(r#"local count, add = 0, C.Book.Add
local sightings, observe = 0, C.Places.Add
C.Places.Add = function(...) sightings = sightings + 1 return observe(...) end
C.Book.Add = function(...) count = count + 1 return add(...) end
HARVEST_ON({kind="unit", via="plate", npc=990, map=MAP, x=100, y=100})
assert(count == 1 and sightings == 1 and C.BookStore.book.npcs[990], "a live record must reach each store once")
local was = C.Claims.Generation()
CompendiumEGLink = {npc={}, builds={}}
assert(C.Claims.Generation() ~= was and not C.BookStore.known())"#);
}

#[test]
fn agent_zone_without_claims() {
    let mut g = claimed();
    g.files("WowCompanion", "Pages");
    g.files("Harvest_Checklist", "Provide");
    assert_eq!(g.eval(include_str!("zone_panel.lua")), "ok");
}

#[test]
fn agent_cold_window() {
    let mut g = world(
        71346,
        &[
            json!("s\t100\tlogin\tc1\t1\t1\t1\t1\t41\n"),
            json!("s\t200\treload\tc1\t1\t1\t1\t1\t41\n"),
        ],
    );
    assert_eq!(g.eval(include_str!("cold_window.lua")), "ok");
}

#[test]
fn agent_startup() {
    for (chunks, case) in [(json!([]), "warmed"), (json!([""]), "first_use")] {
        Game::setup(Input::Journal(chunks, 71309), false).fixture(case);
    }
    let mut g = Game::setup(Input::Packs, false);
    g.window();
    g.fixture("pack_clock");
}
