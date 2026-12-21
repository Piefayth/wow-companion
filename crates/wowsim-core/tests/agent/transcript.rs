use super::*;
fn jobs() -> Game {
    let mut g = Game::window();
    g.case("jobs");
    g.files("_Link", "Catalog Wire Strip");
    g.files("_Agent", "JobsModel Jobs");
    g
}
#[test]
fn inlay() {
    Game::window().case("inlay")
}
#[test]
fn live() {
    assert_eq!(Game::window().eval(include_str!("live.lua")), "grew");
}
#[test]
fn rejoin() {
    jobs().case("rejoin")
}
#[test]
fn heartbeat() {
    assert_eq!(
        jobs().eval(include_str!("heartbeat.lua")),
        "unheard: |cff9d9d9dcompanion not heard from|r, cancel greyed\nheard: 30s  working, cancel on\nunheard: |cff9d9d9dcompanion not heard from|r, cancel greyed\nended unheard: |cffff7777failed|r\ncommand unheard: drawn nil, told false\ncommand heard: drawn compact, told nil"
    );
}
#[test]
fn drawer() {
    let mut g = jobs();
    g.files("_Window", "Drawer");
    g.files("_Agent", "ConvMenu");
    g.case("details")
}
#[test]
fn reply_order() {
    let mut g = jobs();
    g.case("agent");
    g.files("_Agent", "Agent");
    g.case("reply_order")
}
#[test]
fn switching() {
    for mouse in [true, false] {
        for case in ["switch", "atomic"] {
            let mut g = jobs();
            g.case("agent");
            g.files("_Agent", "Agent");
            g.run(&format!("MOUSE={mouse}"));
            g.case(case)
        }
    }
}
