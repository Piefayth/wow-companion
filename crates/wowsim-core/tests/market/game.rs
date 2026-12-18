use serde_json::{Value, json};
use std::{fs, path::Path, sync::OnceLock};
use wowsim_core::{pack::load_headless, vm::Simulator};
pub const ROOT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../");
pub fn read(path: &str) -> String {
    fs::read_to_string(Path::new(ROOT).join(path))
        .unwrap_or_else(|e| panic!("{path}: {e}"))
        .replace('\r', "")
}
fn addon(name: &str) -> String {
    read(&format!("addon/WowCompanion{name}.lua"))
}
fn block<'a>(src: &'a str, tag: &str) -> &'a str {
    src.split_once(&format!("-- {tag} >>>"))
        .unwrap()
        .1
        .split_once('\n')
        .unwrap()
        .1
        .split_once(&format!("-- <<< {tag}"))
        .unwrap()
        .0
}
pub fn function<'a>(src: &'a str, start: &str) -> &'a str {
    let line = src
        .lines()
        .find(|l| l.trim_start().starts_with(start))
        .unwrap_or_else(|| panic!("missing {start}"));
    let tail = &src[src.find(line).unwrap()..];
    let end = format!("\n{}end\n", &line[..line.len() - line.trim_start().len()]);
    &tail[..tail.find(&end).unwrap() + end.len()]
}
pub struct Game(Simulator);
impl Game {
    pub fn new() -> Self {
        static METHODS: OnceLock<Value> = OnceLock::new();
        let methods = METHODS.get_or_init(|| {
            let mut methods = json!({});
            for line in include_str!("../../../../docs/api-1.60.1-signatures.txt").lines() {
                if let Some((_, method)) = line.split_once('(').and_then(|(n, _)| n.split_once(':'))
                {
                    methods[method] = json!(true)
                }
            }
            methods
        });
        let mut g = Self(load_headless(Default::default()).unwrap());
        g.run(include_str!("../addons/load_all/client.lua"));
        g.0.call_chunk_json(include_str!("base.lua"), "@base", methods)
            .unwrap();
        let startup = addon("/Startup");
        g.run(&format!(
            "local function kept(WC)\n{}\nend
 setmetatable(_G,{{__newindex=function(t,k,v)
 if k=='WC' and type(v)=='table' and not rawget(v,'Kept') then kept(v) end
 rawset(t,k,v) end}})",
            block(&startup, "kept")
        ));
        g
    }
    #[track_caller]
    pub fn run(&mut self, s: &str) {
        self.0.exec(s).unwrap()
    }
    pub fn fixture(&mut self, name: &str) {
        self.0
            .exec_file(
                &Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("tests/market/{name}.lua")),
            )
            .unwrap()
    }
    pub fn result(&mut self, name: &str, var: &str) {
        let src = read(&format!("crates/wowsim-core/tests/market/{name}.lua"));
        self.0
            .exec_named(
                &format!("{var} = (function()\n{src}\nend)()"),
                &format!("@{name}.lua"),
            )
            .unwrap()
    }
    pub fn files(&mut self, dir: &str, files: &str) {
        let private = if dir == "_Market" {
            "Market or {}"
        } else {
            "{}"
        };
        for name in files.split_whitespace() {
            let path = format!("{dir}/{name}");
            self.0
                .exec_named(
                    &format!(
                        "(function(...)\n{}\nend)('WowCompanion{dir}',{private})",
                        addon(&path)
                    ),
                    &format!("@{name}.lua"),
                )
                .unwrap()
        }
    }
    pub fn reload(&mut self, name: &str) {
        self.run(&format!(
            "local handlers={{}}\n{}\nrunFile(function(...)\n{}\nend,'WowCompanion_Market')",
            block(&addon("_Link/Link"), "dev_load"),
            addon(&format!("_Market/{name}"))
        ))
    }
    pub fn eval(&mut self, s: &str) -> Value {
        self.call(s, &Value::Null)
    }
    pub fn call(&mut self, s: &str, v: &Value) -> Value {
        self.0.eval_json(s, "=observation", v).unwrap()
    }
    pub fn engine(&mut self, names: &str) {
        let src = addon("/Engine");
        for name in names.split_whitespace() {
            self.run(function(&src, &format!("function WC.{name}(")))
        }
    }
    pub fn presses(&mut self) {
        self.fixture("debugstack");
        self.run(&format!(
            "WC = WC or {{}}\n{}",
            block(&addon("/Engine"), "gate")
        ));
        self.run("if not WC.InCombat then function WC.InCombat() return InCombatLockdown and InCombatLockdown() == true or false end end");
        self.engine("CombatOff")
    }
    fn offers(&mut self) {
        self.run(&format!(
            "local E = WC.Errands\n{}",
            block(&addon("_Errands/Errands"), "offers")
        ))
    }
    pub fn ui() -> Self {
        let mut g = Self::new();
        g.run(include_str!("../../../../tools/luagame_ui.lua"));
        g.run("UIParent._pw,UIParent._ph=1280,800");
        g
    }
    pub fn shop() -> Self {
        let mut g = Self::ui();
        g.fixture("counter_game");
        let engine = addon("/Engine");
        g.run(&format!("{}\n{}\nWINDOW = CreateFrame('Frame', nil, UIParent) WELL = CreateFrame('Frame', nil, WINDOW)
 GamepadMode = {{ FrameControlsManager = {{ isUIFocused = true, focusedFrame = WINDOW }} }}
 InputUtil = {{ IsGamepadUIEnabled = function() return true end }}
 {}\n{}",include_str!("bid.lua"),function(&addon("_Market/Trade"),"function T.BidQuote("),function(&engine,"local function manager()"),function(&engine,"function WC.IsFocused(")));
        g
    }
    fn page(&mut self) {
        self.files("","ItemNames Background Style StyleControls StyleTip StyleSummary StyleList Motion ScrollBar Chart Lines MapView Nav Row PageChrome");
        self.files("_ToolPage", "ToolPage ToolMouse");
        let window = addon("_Window/Window");
        let layout = window
            .lines()
            .filter(|l| l.contains("local RIM =") || l.contains("local SIZES ="))
            .collect::<Vec<_>>()
            .join("\n");
        self.run(&format!(
            "{layout}\nPAGE_WIDTHS={{}} for i,s in ipairs(SIZES) do PAGE_WIDTHS[i]=s[1]-2*RIM end"
        ));
        self.run("PAGE = CreateFrame('Frame', nil, WELL) PAGE.host = { head = CreateFrame('Frame', nil, PAGE), setAnchor = function(x, to) CURSOR_ANCHOR = { to and to.parent, x, to } end }")
    }
    fn trading_page(&mut self) {
        self.page();
        self.files("_ToolPage", "Typing");
        self.files("_Counter", "AuctionBuy AuctionBuying");
        self.run("STYLE_MONEY = WC.Style.Money WC.Style.Money = function(c) return math.floor(c) .. 'c' end");
    }
    pub fn route() -> Self {
        let mut g = Self::shop();
        g.files("_Market", "ReadModel");
        g.presses();
        g.fixture("steps");
        g.engine("ChildFrame");
        g.offers();
        g.page();
        g.files("_Errands", "ErrandsRoute");
        g.run(
            "local make = WC.ToolPage function WC.ToolPage(...) TOOL = make(...) return TOOL end",
        );
        g
    }
    pub fn mail() -> Self {
        let mut g = Self::shop();
        g.fixture("inbox");
        g.presses();
        g.engine("ChildFrame Pointed");
        g.trading_page();
        g.files("_Counter", "MailPlaces");
        g
    }
    pub fn counter() -> Self {
        let mut g = Self::shop();
        g.files("_Market", "ReadModel");
        g.presses();
        g.engine("ChildFrame Pointed");
        g.fixture("counter_errands");
        g.offers();
        g.files("_Market", "PostModel");
        g.run("Market = {}");
        g.files("_Market", "HouseQueue");
        g.run(&format!(
            "{}\n{}",
            include_str!("posting.lua"),
            function(&addon("_Market/Trade"), "function T.PostQuote(")
        ));
        g.run(&format!("{}\nWC.Market.Bonuses = bonusesOf WC.Market.Version = function(link) return WC.Market.Bonuses(link) or '' end",function(&addon("_Market/Market"),"local function bonusesOf(")));
        g.trading_page();
        g.files("_Counter", "AuctionCounter");
        g.fixture("indicators");
        g
    }
    pub fn keys(&mut self) {
        self.fixture("window");
        self.files("_Window", "WindowKeys");
        self.run(&format!(
            "local WC={{}}\n{}\nCHATLINK=WC.ChatLink",
            function(&addon("/Engine"), "function WC.ChatLink(")
        ))
    }
    pub fn worth(&mut self) {
        self.run(&format!(
            "local S = WC.Style\n{}",
            function(&addon("_ToolPage/ToolPage"), "local WORTH =")
        ))
    }
    pub fn errands(&mut self) {
        self.files("", "LiveValue Aim");
        self.files("_Errands", "ErrandsStore Route Errands")
    }
}
