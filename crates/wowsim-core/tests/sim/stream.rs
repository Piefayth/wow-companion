use super::*;
use storyboard::stream::{connected, deliver};

#[test]
fn combat_stream() {
    let saved = connected(&root(), include_str!("combat.json"), |s| {
        s.do_op(json!({"op":"size","size":"medium"}));
        s.do_op(json!({"op":"goto","screen":"chat"}));
        deliver(s)?;
        s.tick(0.05, 4).unwrap();
        s.lua(
            r#"
            assert(WC.Panel.Title("")=="Live Raid Prep")
            local create=CreateFrame
            function CreateFrame(kind,name,parent,...)
                assert(parent==nil,debug.traceback())
                return create(kind,name,parent,...)
            end
            local command=WowCompanion_Strip.Command
            function WowCompanion_Strip.Command(cmd,...)
                assert(cmd~="stream","unexpected resync")
                return command(cmd,...)
            end
        "#,
        );
        s.sim.combat(true).unwrap();
        s.lua("assert(InCombatLockdown()) Stage()");
        let mut peak = 0;
        let mut frame_peak = 0;
        let mut settled = None;
        for i in 1..=120 {
            let before = s.lua("return debug.instructions()").as_i64().unwrap();
            s.frames(1);
            let row =
                s.lua("local n=debug.instructions() local _,ms=WC.Perf.Used('Link stream') return {n,ms,Delivered()}");
            frame_peak = frame_peak.max(row[0].as_i64().unwrap() - before);
            peak = peak.max((row[1].as_f64().unwrap() * 131072.) as i64);
            if settled.is_some() {
                assert_eq!(row[2], true);
            } else if row[2] == true {
                settled = Some(i);
            }
        }
        assert!(settled.unwrap() < 120);
        assert!(
            0 < peak && peak <= frame_peak && frame_peak <= 1000 * 131072 / 60,
            "{peak} {frame_peak}"
        );
        s.lua("assert(WC.Panel.Title('')=='Raid Supplies')");
        s.sim.combat(false).unwrap();
        s.tick(0.05, 3).unwrap();
        s.clean();
        Ok(s.lua("return WowCompanionPanelsDB"))
    })
    .unwrap();
    session(&root(), &[], |s| {
        s.sim
            .call_chunk_json(
                "WowCompanionPanelsDB=...",
                "@SavedVariables/WowCompanion_Panels.lua",
                &saved,
            )
            .unwrap();
        s.do_op(json!({"op":"boot"}));
        s.lua("assert(WC.Panel.Title('')=='Raid Supplies')");
        s.lua("WowCompanion_TaintAudit.Start()");
        s.frames(120);
        s.lua("local r=WowCompanion_TaintAudit.result assert(r.done and #r.hits==0)");
        s.clean();
    })
}
