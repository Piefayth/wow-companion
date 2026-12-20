use super::*;
use storyboard::stream::{connected, deliver};

fn panel(rev: u64, first: usize, body: V) -> Vec<V> {
    use std::process::{Command, Stdio};
    let mut encoder = Command::new(root().join("../target/debug/wow-companion.exe"))
        .arg("sim-stream")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    serde_json::to_writer(encoder.stdin.take().unwrap(),&json!({
        "slot":"","rev":rev,"page":rev,"job":0,"writer":0,"generation":1,"seq":rev,"first":first,"body":body
    })).unwrap();
    let output = encoder.wait_with_output().unwrap();
    assert!(output.status.success());
    serde_json::from_slice(&output.stdout).unwrap()
}
#[test]
fn combat_stream() {
    // Harvest samples GetUnitSpeed while the stream is in flight. Delivery
    // must work for both answers to the unmeasured combat predicate.
    for stats in [false, true] {
        stream_with_unit_stats(stats);
    }
}

fn stream_with_unit_stats(stats: bool) {
    let prep = panel(
        1,
        1,
        json!({"title":"Live Raid Prep","lead":"Streamed over FSB2 on idle slot","sections":[
            {"kind":"facts","label":"Checklist","rows":[{"label":"Elixirs","kind":"count","n":5},{"label":"Flasks","kind":"count","n":2}]},
            {"kind":"list","label":"Supplies","entries":[{"to":"item:8170","note":"Rugged Leather"}]}
        ]}),
    );
    let supplies = panel(
        2,
        prep.len() + 1,
        json!({"title":"Raid Supplies","sections":[
            {"kind":"facts","label":"Updated","rows":[{"label":"Elixirs","kind":"count","n":8}]}
        ]}),
    );
    let saved = connected(&root(), &json!([prep,supplies]).to_string(), |s| {
        s.do_op(json!({"op":"size","size":"medium"}));
        s.do_op(json!({"op":"goto","screen":"chat"}));
        deliver(s)?;
        s.run_until_settled(0.05, 120)?;
        s.lua(
            r#"
            assert(WC.Panel.Title("")=="Live Raid Prep")
            local create=CreateFrame
            function CreateFrame(kind,name,parent,...)
                assert(parent==nil,debug.traceback())
                return create(kind,name,parent,...)
            end
            local post=WC.Strip.Post
            function WC.Strip.Post(msg,...)
                assert(msg.kind~="stream","unexpected resync")
                return post(msg,...)
            end
        "#,
        );
        s.lua(&format!("SIM_MEASURE_SECRET({{'Combat'}},'SecretWhenUnitStatsRestricted',{stats},'player')"));
        s.sim.combat(true).unwrap();
        s.lua("assert(InCombatLockdown()) Stage()");
        let mut peak = 0;
        let mut frame_peak = 0;
        let mut delivered = None;
        let mut settled = false;
        for _ in 1..=120 {
            let before = s.lua("return debug.instructions()").as_i64().unwrap();
            s.frames(1);
            let row =
                s.lua("local n=debug.instructions() local _,ms=WC.Perf.Used('Link stream') return {n,ms,Delivered()}");
            frame_peak = frame_peak.max(row[0].as_i64().unwrap() - before);
            peak = peak.max((row[1].as_f64().unwrap() * latency::PER_MS as f64) as i64);
            if delivered.is_some() {
                assert_eq!(row[2], true);
            }
            if row[2] == true {
                let screen = s.lua("return ScreenFingerprint()");
                if delivered.as_ref() == Some(&screen) {
                    settled = true;
                    break;
                }
                delivered = Some(screen);
            }
        }
        assert!(settled, "stream delivery did not stabilize");
        assert!(
            0 < peak && peak <= frame_peak && frame_peak <= latency::BUDGET,
            "{peak} {frame_peak}"
        );
        s.lua("assert(WC.Panel.Title('')=='Raid Supplies')");
        s.sim.combat(false).unwrap();
        s.run_until_settled(0.05, 120)?;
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
        s.audit_client();
    })
}
mod fullstack;
