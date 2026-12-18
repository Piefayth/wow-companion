use super::*;
use serde_json::json;
fn game(loaded: bool) -> Game {
    let mut g = Game::new();
    g.case("save");
    if loaded {
        g.run("FIRE('ADDON_LOADED','WowCompanion_Travel')")
    }
    g.run(&format!("local E=WC.Kept('Engine') local function kept(key) E[key]=E[key] or {{}} return E[key] end\n{}",section(&addon("/Engine"),"-- An addon's own saved table","\nend\n")));
    g
}
#[test]
fn constants() {
    use std::fmt::Write;
    let mut rng = random::Random::new(71346);
    let mut g = game(false);
    let limit = g.eval("return WC.SAVE_LIMIT").as_u64().unwrap() as u32;
    for target in [limit - 2, limit - 1, limit, limit + 1, limit + 3000] {
        let n = rng.below(2000);
        let shared = rng.below(50);
        let used = 5 + 2 * n + shared + u32::from(shared > 0);
        let mut s = String::from("SaveProbe={keyed={");
        for i in 0..n {
            writeln!(s, "k{i}='v{i}',").unwrap()
        }
        s.push_str("},shared={");
        for i in 0..shared {
            writeln!(s, "s{i}=7,").unwrap()
        }
        s.push_str("},flag=true,arr={");
        for i in 0..target - used {
            writeln!(s, "{},", 100000 + i).unwrap()
        }
        s.push_str("}}");
        let count=g.call("local f=loadstring(...) if not f then return false end f() return WC.SaveConstants('SaveProbe')",&json!(s));
        assert_eq!(
            count,
            if target <= limit {
                json!(target)
            } else {
                json!(false)
            }
        );
    }
}
#[test]
fn logout() {
    let mut g = game(false);
    g.files("_Agent", "ModuleSaves");
    g.case("logout");
    g.run(r#"
assert(WC.Settings('Kept') == EARLY,"settings keep their early table")
assert(EARLY.a == 2 and EARLY.b == 3 and EARLY.c == 4,"saved values override defaults")
assert(table.concat(LOGOUT_ORDER, ',') == 'packer,guard',"guard ran after module packer on PLAYER_LOGOUT")
assert(WowCompanionModulesDB.LatePacker == nil,"the late packer's oversized data dropped")
assert(WowCompanionModulesDB.Hoarder == nil,"the hoarder's data dropped")
assert(WowCompanionModulesDB.Kept ~= nil,"the small module kept")
assert(WowCompanionAgentDB.conv == 'hello',"the conversations kept")
assert(PROBLEMS[1] and (PROBLEMS[1]:find('Hoarder') ~= nil or PROBLEMS[1]:find('LatePacker') ~= nil),"a problem names it")
assert(WC.SaveConstants('WowCompanionAgentDB', 'WowCompanionModulesDB') <= WC.SAVE_SAFE,"the save now fits")
 "#);
}
#[test]
fn loading() {
    game(false).case("saved");
    for (loaded, case, expected) in [
        (
            false,
            include_str!("late.lua"),
            json!([true, "table", 1, true, true]),
        ),
        (
            true,
            include_str!("upgrade.lua"),
            json!(["table", true, "ok", true]),
        ),
    ] {
        assert_eq!(
            game(loaded).eval(&format!("return {{(function()\n{case}\nend)()}}")),
            expected
        )
    }
}
