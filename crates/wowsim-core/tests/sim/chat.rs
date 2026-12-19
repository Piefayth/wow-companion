use super::*;

fn chat(setup: &str, check: impl Fn(&mut Session, bool)) {
    storyboard::stream::connected(&root(), "[]", |s| {
        s.lua(
            r#"
            WC.Stream.Stop("paused")
            local log = {}
            for n=1,40 do
                log[n] = {who="you", at=time()-40+n, text="Check the house " .. n}
            end
            WowCompanionAgentDB.log = log
            Resize("medium")
            Navigate("chat")
            Mode(false)
        "#,
        );
        s.lua(setup);
        for armed in [false, true] {
            if armed {
                s.sim.event("LOADING_SCREEN_ENABLED", ())?;
                s.sim.event("LOADING_SCREEN_DISABLED", ())?;
            }
            s.wait_until(
                0.05,
                120,
                &format!("return WC.Stream.State().armed == {armed}"),
            )?;
            s.run_until_settled(0.05, 120)?;
            assert_eq!(s.lua("return WC.Stream.State().armed"), armed);
            check(s, armed);
            s.clean();
        }
        Ok(())
    })
    .unwrap()
}

#[test]
fn controls() {
    chat(
        r#"
        local chat = WC.Transcript.Current()
        chat:Batch(true)
        chat:AppendHistory("")
        chat:Batch(false)
        function offset() return WC.Transcript.Current().scroll:GetVerticalScroll() end
        function tab() return WC.WindowStore.Built():GetAttribute("tab") end
    "#,
        |s, _| {
            s.lua("bottom=offset() assert(bottom>0)");
            for (button, test) in [
                ("UP", "offset()<bottom"),
                ("DOWN", "offset()==bottom"),
                ("RIGHT", "WowCompanion_ViewSlot()=='l1'"),
                ("LEFT", "WowCompanion_ViewSlot()==''"),
                ("TRIANGLE", "WC.Drawer.Open()"),
                ("CIRCLE", "not WC.Drawer.Open()"),
                ("L1", "tab()~='Chat'"),
                ("R1", "tab()=='Chat'"),
                ("R1", "tab()~='Chat'"),
                ("L1", "tab()=='Chat'"),
                ("CIRCLE", "not WC.WindowStore.Built():IsShown()"),
            ] {
                s.pad(button, "press", 0.).unwrap();
                s.lua(&format!("assert({test}, '{button}')"));
            }
            s.lua("Navigate('chat')");
        },
    );
}

#[test]
fn cancel_one_job() {
    chat(
        r#"
        function job(id, state) WC.Jobs.Mail({{slot="",job=id,state=state}}) end
        function cancelPrompt()
            local p = WC.Jobs.CancelPrompt()
            return p and p[2]
        end
    "#,
        |s, armed| {
            let id = if armed { 12 } else { 10 };
            s.lua(&format!("old={id} new=old+1 job(old,'running')"));
            s.pad("SQUARE", "press", 0.).unwrap();
            s.lua("assert(cancelPrompt()=='Hold to cancel')");
            s.pad("SQUARE", "down", 0.).unwrap();
            s.tick(0.9, 1).unwrap();
            s.lua("assert(cancelPrompt()=='Release') job(old,'answered') job(new,'running')");
            s.pad("SQUARE", "up", 0.).unwrap();
            s.lua(
                "assert(cancelPrompt()=='Hold to cancel' and WC.Jobs.Model():WorkStatus('')==nil)",
            );
            s.pad("SQUARE", "down", 0.).unwrap();
            s.tick(0.9, 1).unwrap();
            s.pad("SQUARE", "up", 0.).unwrap();
            s.lua("assert(WC.Jobs.Model():WorkStatus('')=='cancelling' and cancelPrompt()==nil) job(new,'cancelled')");
        },
    );
}
