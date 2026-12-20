use super::*;

#[test]
fn sandbox() {
    let mut g = Game::sandbox();
    g.case("permissions");
    g.case("presses")
}

#[test]
fn bars() {
    let mut g = Game::new();
    g.case("bars");
    g.files("_Agent", "AgentStore Chords Steps Export");
    g.case("placement");
    let guide = read("agent/rules.md") + &read("agent/gear.md");
    for example in ["spell 5179", "macro Forms", "empty"] {
        assert!(guide.contains(&format!("{example:?}")))
    }
}

#[test]
fn export() {
    let mut g = Game::new();
    g.case("export");
    g.files("", "LiveValue");
    g.files("_Agent", "AgentStore Chords");
    g.run("WC.Chords.actionFrames=function() return FRAMES end");
    g.files("_Agent", "Export");
    g.case("sections");
    let names = g.eval("return WowCompanion_ExportText('bars')");
    let names = names
        .as_str()
        .unwrap()
        .strip_prefix("no section \"bars\"; the sections: ")
        .unwrap();
    let named = regex::Regex::new(r#"WowCompanion_ExportText\("([^"<]+)"\)"#).unwrap();
    let mut any = false;
    for file in wowsim_core::record::read_dir(std::path::Path::new(game::ROOT).join("agent")).unwrap() {
        let path = file.unwrap().path();
        if path.extension().is_some_and(|e| e == "md") {
            for cap in named.captures_iter(&wowsim_core::record::read_to_string(path).unwrap()) {
                any = true;
                assert!(names.contains(&format!("{:?}", &cap[1])), "{}", &cap[1])
            }
        }
    }
    assert!(any);
    g.case("skills");
    g.run(r#"local function skills() return WowCompanion_ExportText("skills") end
 assert(contains(skills(),"Mining (186) 42/75") and not contains(skills(),"-- incomplete:"))
 for key,row in pairs({rank="Mining (186) nil/75",maxRank="Mining (186) 42/nil",skillLineID="Mining 42/75"}) do
 local v=mining[key] mining[key]=nil
 assert(contains(skills(),row) and contains(skills(),"-- incomplete: some skills were not read"))
 mining[key]=v
 end"#);
    g.case("equipped");
    let equipped = g.eval("return WowCompanion_ExportText('equipped')");
    let eq = equipped.as_str().unwrap();
    assert!(
        eq.contains("link item:11973:0:0:0:0:0:-18:12345:60:0:0:0:0")
            && !eq.contains("252534) ilvl 47, link")
    );
}
