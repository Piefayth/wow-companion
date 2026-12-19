use super::*;
fn preview() -> Game {
    let mut g = Game::new();
    g.case("dev");
    g.presses();
    g.run(&format!(
        "local handlers={{}}\n{}\nreceive=handlers.ask WC.Link.PreviewOwner=previewOwner",
        game::block(&addon("_Link/Link"), "dev_load")
    ));
    g.run(&format!(
        "STYLE=[==[{}]==] NEW=[==[{}]==] assert(loadstring(STYLE))()",
        include_str!("style.lua"),
        include_str!("changed.lua")
    ));
    g
}
#[test]
fn edits() {
    let mut g = preview();
    g.run(
        r#"local S=WC.Style function PAGE_DRAWS() return S.Name(),S.NEW end
 COUNTER=[=[local press, pressing = WC.Press, WC.Pressing
WC.Counter = WC.Counter or {}
function WC.Counter.Act() if pressing() then DID[#DID + 1] = "act" end end
function WC.Counter.Post() press("Post", WC.Counter.Act) end
]=]"#,
    );
    g.case("edits")
}
fn session() -> Game {
    let mut g = preview();
    g.case("widgets");
    g.case("session");
    let src = addon("_Agent/Agent");
    let start = src.find("local function windowOpen()").unwrap();
    let end = src.find("function WC.Link.PreviewWindow()").unwrap();
    g.run(&src[start..end + src[end..].find("\nend").unwrap() + 4]);
    let tool = read("tools/preview.py");
    let chunk = |name: &str| {
        tool.split_once(&format!("{name} = r\"\"\""))
            .unwrap()
            .1
            .split_once("\"\"\"")
            .unwrap()
            .0
    };
    let open = chunk("OPEN")
        .replace("%(open_s)s", "0.3")
        .replace("%(tab)s", "'Chat'")
        .replace(
            "%(setup)s",
            "P.Undo(function() undos=undos+1 end) if setup then setup() end",
        );
    g.run(&format!(
        "function opening(P) {open}\nend function bounds(P) {}\nend",
        chunk("BOUNDS")
    ));
    g.case("lease");
    g
}
#[test]
fn ownership() {
    session().case("lifecycle");
    for code in [
        "assert(starts(loadPreview('overlay','none'),'PREVIEW')) open('overlay') tip=WCPreview.Root():CreateFontString() assert(tip:IsVisible()) assert(starts(release('overlay'),'RESTORED: ')) tip:GetParent():Show() tip:Show() assert(not tip:IsVisible())",
        "assert(starts(loadPreview('overlay','none'),'PREVIEW')) assert(starts(release('overlay'),'RESTORED: ')) other=CreateFrame('Frame',nil,UIParent) art=other:CreateTexture() title=win:CreateFontString() assert(starts(loadPreview('moved','overlay'),'PREVIEW')) art:SetParent(win.pages.Chat) other:SetParent(win) title:SetParent(nil) local r=release('moved') assert(contains(r,'changed parents') and contains(r,'/reload')) assert(other:GetParent()==UIParent and art:GetParent()==other and art:IsVisible() and title:GetParent()==win)",
        "assert(starts(loadPreview('shared','none'),'PREVIEW')) other=CreateFrame('Frame',nil,UIParent) art=other:CreateTexture() advance(121) assert(contains(WCPreview.result,'outside the preview window') and other:GetParent()==UIParent and art:IsVisible()) local r=loadPreview('next','shared') assert(starts(r,'PREVIEW') and contains(r,'Previous preview: RESTORE UNVERIFIED'))",
        "assert(starts(loadPreview('reused','none',nil,'saved:SetParent(win); saved:Show()'),'PREVIEW')) open('reused') saved=WCPreview.Root():CreateTexture() local r=release('reused') assert(starts(r,'RELOAD REQUIRED') and contains(r,'after restoring the installed files')) win:Show() saved:Show() assert(not saved:IsVisible())",
    ] {
        session().run(code)
    }
}
#[test]
fn widgets() {
    for stop in ["release", "expiry", "partial", "combat", "refused"] {
        let mut g = session();
        g.run(&format!(
            "stop='{stop}' installed=[=[{}]=] branch=[=[{}]=]",
            include_str!("installed.lua"),
            include_str!("branch.lua")
        ));
        g.case("installed");
        g.case("original");
        g.case("lazy");
        g.case("restore");
        if stop == "refused" {
            g.run("assert(contains(WCPreview.result,'client refused this parent change') and not Addon.state.UI.label.shown)")
        } else {
            g.case("released")
        }
    }
}
#[test]
fn release_and_expiry() {
    for stop in ["loaded", "held", "release", "renew", "setup"] {
        let mut g = session();
        g.run(&format!("stop='{stop}'"));
        g.case("expiry")
    }
}
#[test]
fn holder_death() {
    use std::{
        env,
        io::{BufRead, BufReader, Write},
        process::{Command, Stdio},
        time::Instant,
    };
    use wow_companion_settings::{lock_file, lock_file_until};
    if let Some(path) = env::var_os("WC_PREVIEW_TEST_LOCK") {
        let _owner = lock_file(std::path::Path::new(&path)).unwrap();
        println!("locked");
        std::io::stdout().flush().unwrap();
        std::io::stdin().read_line(&mut String::new()).unwrap();
        return;
    }
    let dir = temp::Temp::new("preview");
    let path = dir.0.join("game-preview.lock");
    let mut holder = Command::new(env::current_exe().unwrap())
        .args(["--exact", "preview::holder_death", "--nocapture"])
        .env("WC_PREVIEW_TEST_LOCK", &path)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let ready = BufReader::new(holder.stdout.take().unwrap())
        .lines()
        .any(|line| line.unwrap().ends_with("locked"));
    let contested = lock_file_until(&path, Some(Instant::now()));
    holder.kill().unwrap();
    holder.wait().unwrap();
    assert!(ready);
    assert_eq!(contested.unwrap_err().kind(), std::io::ErrorKind::TimedOut);
    lock_file_until(&path, Some(Instant::now())).unwrap();
}
