use super::*;
#[test]
fn slots() {
    Game::new().run(
        &[
            include_str!("slots_setup.lua"),
            section(
                &addon("_Link/Link"),
                "-- Running low on slots",
                "local function receive",
            ),
            include_str!("slots.lua"),
        ]
        .join("\n"),
    )
}
#[test]
fn dispatch() {
    let mut g = Game::window();
    g.case("jobs");
    g.case("agent");
    g.run(
        r#"
handlers, errors = {}, {}
WC.Problem=function(text) errors[#errors+1]=text end
WC.Link.Handle=function(k,fn) handlers[k]=fn end
WC.Perf.Call=function(_,fn,...) return pcall(fn,...) end
local send=WC.Send
WC.Send=function(...)
    local ok,err=pcall(send,...)
    if not ok then errors[#errors+1]=err end
end
WC.ChatTab={PublishSlots=function() end}"#,
    );
    g.files("_Agent", "JobsModel Jobs Steps Agent");
    g.files("_Link", "Catalog Wire Strip");
    g.run(
        &[
            include_str!("receive.lua"),
            section(
                &addon("_Link/Link"),
                "-- One message,",
                "-- The inbox, read through",
            ),
            include_str!("receipt.lua"),
        ]
        .join("\n"),
    )
}
#[test]
fn retries() {
    let mut g = Game::sandbox();
    g.files("_Link", "Catalog Wire");
    g.run(
        &[
            include_str!("questions.lua"),
            section(
                &addon("_Link/Link"),
                "local questions = {}",
                "-- The inbox, read through",
            ),
            include_str!("retry.lua"),
        ]
        .join("\n"),
    );
    g.files("_Agent", "Steps");
    g.case("steps")
}
#[test]
fn revisions() {
    let mut g = Game::new();
    g.case("revisions");
    g.files("", "Background");
    g.files(
        "_Link",
        "Catalog Wire Strip Conversations CompanionSettings",
    );
    let link = addon("_Link/Link");
    g.run(section(
        &link,
        "function handlers.notice",
        "-- dev_load >>>",
    ));
    g.run(
        &[
            section(
                &addon("_Agent/ChatTab"),
                "local function editor(slot)",
                "local function writingSurface",
            ),
            include_str!("editor.lua"),
            section(&link, "local held, releases", "local streaming, mismatch"),
            include_str!("drafts_received.lua"),
        ]
        .join("\n"),
    )
}
