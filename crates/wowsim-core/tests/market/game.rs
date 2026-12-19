#[path = "../shared/game.rs"]
mod shared;
pub use shared::*;
impl Game {
    pub fn reload(&mut self, name: &str) {
        self.run(&format!(
            "local handlers={{}}\n{}\nrunFile(function(...)\n{}\nend,'WowCompanion_Market')",
            block(&addon("_Link/Link"), "dev_load"),
            addon(&format!("_Market/{name}"))
        ))
    }

    pub fn result(&mut self, name: &str, var: &str) {
        let src = read(&format!("crates/wowsim-core/tests/market/{name}.lua"));
        self.run(&format!("{var} = (function()\n{src}\nend)()"))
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
