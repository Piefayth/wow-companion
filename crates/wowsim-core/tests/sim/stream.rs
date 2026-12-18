use super::*;

// FSB2 batches captured from the companion's sim-stream encoder, in publication order.
pub(super) fn connected<T>(name: &str, batches: &str, f: impl FnOnce(&mut Session) -> T) -> T {
    let temp = Temp::new(name);
    let extra = [1, 2, 3].map(|n| {
        let id = format!("WowCompanion_S{n:03}");
        let path = temp.0.join(&id);
        fs::create_dir(&path).unwrap();
        fs::write(path.join(format!("{id}.toc")), "## LoadOnDemand: 1\nMail.lua\n").unwrap();
        fs::write(
            path.join("Mail.lua"),
            format!(
                r#"
            WowCompanion_Mail={{v=WC.Wire.Version,owner=UnitGUID("player"),session=WC.Link.Loads(),set=0,bell={n},
                stream={{v=WC.Wire.Version,build="sim",generation=1,capacity=8192,next_slot=1,next_seq=1}}}}
        "#
            ),
        )
        .unwrap();
        path
    });
    session(&root(), &extra, |s| {
        s.lua(r#"WowCompanionLinkDB={mailOwner=UnitGUID("player")} SetCVar("Sound_MasterVolume","1") SetCVar("Sound_EnableSoundWhenGameIsInBG","1")"#);
        s.do_op(json!({"op":"boot"}));
        s.sim
            .call_host_chunk_json(
                include_str!("stream.lua"),
                "@stream_fixture",
                &serde_json::from_str(batches).unwrap(),
            )
            .unwrap();
        s.lua("Pulse='a'");
        s.tick(0.25, 6).unwrap();
        s.lua("Pulse='b'");
        s.tick(0.25, 11).unwrap();
        s.lua("assert(WC.Link.Unheard()==nil)");
        s.frames(30);
        s.lua("assert(Delivered())");
        s.do_op(json!({"op":"size","size":"medium"}));
        s.do_op(json!({"op":"goto","screen":"chat"}));
        f(s)
    })
}
pub(super) fn deliver(s: &mut Session) {
    s.lua("Stage()");
    for _ in 0..80 {
        s.tick(0.05, 1).unwrap();
        if s.lua("return Delivered()") == true {
            return;
        }
    }
    panic!("stream did not settle")
}
#[test]
fn combat_stream() {
    let saved = connected("combat", include_str!("combat.json"), |s| {
        deliver(s);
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
        s.lua("return WowCompanionPanelsDB")
    });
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
