use super::*;
#[test]
fn controls() {
    client(|py| {
        let s = inputs(py)?;
        s.lua(
            r#"local log = {}
for n=1,40 do
    log[n] = {who="you", at=time()-40+n, text="Check the house " .. n}
end
WowCompanionAgentDB.log = log"#,
        )?;
        s.open("Chat")?;
        s.mode("controller")?;
        s.lua(r#"local chat = WC.Transcript.Current() chat:Batch(true) chat:AppendHistory("") chat:Batch(false)
function offset() return WC.Transcript.Current().scroll:GetVerticalScroll() end
function tab() return WC.WindowStore.Built():GetAttribute("tab") end"#)?;
        let link = s.getattr("link")?;
        for armed in [false, true] {
            if armed {
                link.call_method0("connect")?;
                link.call_method0("ensure_stream_armed")?;
            }
            s.tick(0.05, 12)?;
            assert_eq!(
                link.call_method0("stream_state")?
                    .call_method1("get", ("armed",))?
                    .is_truthy()?,
                armed
            );
            s.lua("bottom=offset() assert(bottom>0)")?;
            for (button, test) in [
                ("Up", "offset()<bottom"),
                ("Down", "offset()==bottom"),
                ("Right", "WowCompanion_ViewSlot()=='l1'"),
                ("Left", "WowCompanion_ViewSlot()==''"),
                ("Triangle", "WC.Drawer.Open()"),
                ("Back", "not WC.Drawer.Open()"),
            ] {
                s.tap(button)?;
                s.lua(&format!("assert({test})"))?;
            }
            for (away, back) in [("TabPrev", "TabNext"), ("TabNext", "TabPrev")] {
                s.tap(away)?;
                s.lua("assert(tab()~='Chat')")?;
                s.tap(back)?;
                s.lua("assert(tab()=='Chat')")?;
            }
            s.tap("Back")?;
            s.lua("assert(not WC.WindowStore.Built():IsShown())")?;
            s.open("Chat")?;
        }
        s.clean()
    })
}
#[test]
fn cancel_one_job() {
    client(|py| {
        let s = inputs(py)?;
        s.open("Chat")?;
        s.mode("controller")?;
        let link = s.getattr("link")?;
        link.setattr("stream_ad", false)?;
        link.call_method0("connect")?;
        s.lua(
            r#"function job(id, state)
    WC.Jobs.Mail({{slot="",job=id,state=state}})
end
function cancelPrompt()
    local p = WC.Jobs.CancelPrompt()
    return p and p[2]
end"#,
        )?;
        for (armed, old, new) in [(false, 10, 11), (true, 12, 13)] {
            if armed {
                link.call_method0("ensure_stream_armed")?;
            }
            assert_eq!(
                link.call_method0("stream_state")?
                    .call_method1("get", ("armed",))?
                    .is_truthy()?,
                armed
            );
            s.exec()?.call1(("job(...,'running')", old))?;
            s.tap("Square")?;
            s.lua("assert(cancelPrompt()=='Hold to cancel')")?;
            s.edge("Square", true)?;
            s.tick(0.9, 1)?;
            s.lua("assert(cancelPrompt()=='Release')")?;
            s.exec()?.call1((
                "local old,new=... job(old,'answered') job(new,'running')",
                old,
                new,
            ))?;
            s.edge("Square", false)?;
            s.lua(
                "assert(cancelPrompt()=='Hold to cancel' and WC.Jobs.Model():WorkStatus('')==nil)",
            )?;
            s.edge("Square", true)?;
            s.tick(0.9, 1)?;
            s.edge("Square", false)?;
            s.lua("assert(WC.Jobs.Model():WorkStatus('')=='cancelling' and cancelPrompt()==nil)")?;
            s.exec()?.call1(("job(...,'cancelled')", new))?;
        }
        s.clean()
    })
}
