use super::*;
#[test]
fn widths_and_scroll() {
    let src = addon("WowCompanion_Window/Window.lua");
    let mut g = Game::new();
    let mut code = String::new();
    for key in [
        "PLAQUE_W,",
        "IDLE_HEAD ",
        "RISE,",
        "TABS_X ",
        "TAB_GAP,",
        "SIZES ",
    ] {
        let pat = format!("local {key}");
        code.push_str(
            src.lines()
                .find(|s| s.trim_start().starts_with(&pat))
                .unwrap(),
        );
        code.push('\n');
    }
    code.push_str(&function(&src, "local function tabLay("));
    code.push_str(include_str!("tab_layout.lua"));
    g.exec(&code);
    g.case("scroll");
    g.files(CORE, "ScrollBar");
    g.exec("WC.ScrollBar.Build(CreateFrame(), SCROLL, 0, 1)");
    for (start, range, want) in [(718, 40, 40), (718, -1, 0), (20, 300, 20)] {
        assert_eq!(g.eval(&format!("SCROLL.v={start} SCROLL.range=math.max(0,{range}) for _,f in ipairs(SCROLL.scripts.OnScrollRangeChanged) do f(SCROLL,0,{range}) end return SCROLL.v")),want);
    }
}
#[test]
fn titles_and_focus() {
    let src = addon("WowCompanion_Window/Window.lua");
    for call in [
        "SetTitle(",
        "tab.Text = words:CreateFontString(",
        "tab.Text:SetText(",
    ] {
        assert_eq!(src.matches(call).count(), 1);
    }
    assert!(
        !src[src.find("local function buildTabs(").unwrap()
            ..src.find("local function buildLog(").unwrap()]
            .contains("SetTitle")
    );
    assert!(
        !Regex::new(r"\b(tab|[tT]abs\[[^]]*\]):SetText\(")
            .unwrap()
            .is_match(&src)
    );
    for (head, call) in [
        ("local function render()", "WC.WindowKeys.AimPage(frame)"),
        ("local function indexTabs()", "tab.Text:SetText(names[i])"),
        ("K.addTab = function(name, fill", "indexTabs()"),
    ] {
        assert!(function(&src, head).contains(call));
    }
    let registration = Regex::new(r#"WC\.(?:Companion|Window)\.AddTab\("([^"]+)""#).unwrap();
    let mut files = Vec::new();
    let mut dirs = vec![Path::new(ROOT).join("addon")];
    while let Some(dir) = dirs.pop() {
        for e in wowsim_core::record::read_dir(dir).unwrap() {
            let p = e.unwrap().path();
            if wowsim_core::record::is_dir(&p) {
                dirs.push(p)
            } else if p.extension().is_some_and(|s| s == "lua") {
                files.push(p);
            }
        }
    }
    wc_tickets::par_for_each(&files, usize::MAX, |p| {
        let text = wowsim_core::record::read_to_string(p).unwrap();
        for name in registration.captures_iter(&text) {
            let title = Regex::new(&format!(
                r#"(?:header:SetText\(|drawRuns\(|"PAD2", )\(?"{}(?:"|  )"#,
                regex::escape(&name[1])
            )).unwrap();
            assert!(!title.is_match(&text), "{p:?} repeats the tab name {}", &name[1]);
        }
    });
}
#[test]
fn chrome_clearance() {
    let w = addon("WowCompanion_Window/Window.lua");
    let s = STYLE
        .split_whitespace()
        .map(|n| addon(&format!("{CORE}/{n}.lua")))
        .collect::<Vec<_>>()
        .join("\n");
    let c = addon("WowCompanion_Agent/ConvList.lua");
    let nums = |src: &str, key: &str| {
        src.split_once(&format!("{key} = "))
            .unwrap_or_else(|| panic!("{key}"))
            .1
            .lines()
            .next()
            .unwrap()
            .split(", ")
            .map_while(|n| n.split_whitespace().next()?.parse::<f64>().ok())
            .collect::<Vec<_>>()
    };
    let clear = nums(&s, "Style.CLEAR")[0];
    let inside = |content: f64, height: f64| {
        assert!(
            (height - content) / 2. >= clear - 1e-9,
            "{content} in {height}"
        )
    };
    let legend = nums(&s, "local LEGEND_BOX, LEGEND_PAST");
    inside(
        (legend[0] + 2. * legend[1]) * 0.64,
        nums(&w, "local RULE_FOOT, FOOT")[1],
    );
    let scale = Regex::new(r"scale = (\d+) / (\d+) \}")
        .unwrap()
        .captures(&s)
        .unwrap();
    let factor = scale[1].parse::<f64>().unwrap() / scale[2].parse::<f64>().unwrap();
    let sizes = s
        .split_once("Style.SIZE = {")
        .unwrap()
        .1
        .split_once('}')
        .unwrap()
        .0;
    let face = |k: &str| nums(sizes, k)[0];
    let mark = Regex::new(r#"b\.mark = b:CreateFontString\(nil, "OVERLAY", S\.FONT\.(\w+)\)"#)
        .unwrap()
        .captures(&c)
        .unwrap();
    assert!(!c.contains("b.mark:SetFontObject"));
    let band = nums(&s, "Style.HEAD_H, Style.HEAD_PAD, Style.HEAD_END")[0];
    inside(
        (nums(&c, "local CHORD")[0] * factor).round_ties_even() * face(&mark[1]) / 12.6 / factor,
        band,
    );
    inside(face("title") * 20. / 22., band);
    inside(
        nums(&s, "local ICON")[0],
        2. * nums(&s, "local PAD, GAP, INSET")[0] + face("row"),
    );
    assert!(
        addon("WowCompanion_Compendium/BookList.lua")
            .contains("local ROW_H, HEAD_H = S.SIZE.row + 2 * WELL_PAD")
    );
    inside(24., face("row") + 2. * nums(&s, "Style.PANEL_PAD")[0]);
    inside(face("caption") * 0.69, nums(&s, "Style.CHIP_H")[0]);
    inside(
        face("row") * 0.69,
        nums(&w, "local PLAQUE_W, PLAQUE_H, PLAQUE_UP")[2] - nums(&w, "local IDLE_HEAD")[0],
    );
    assert_eq!(nums(&w, "local RIM")[0] + band, nums(&w, "local BAND")[0]);
    assert!(
        w.contains(r#"band:SetPoint("TOPLEFT", RIM, -RIM)"#)
            && w.contains("band:SetHeight(WC.Style.HEAD_H)")
    );
}
