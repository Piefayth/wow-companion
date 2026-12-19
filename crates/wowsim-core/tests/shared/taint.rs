use serde_json::Value as Json;
use wowsim_core::{lua_ffi::Result, vm::Simulator};

// TaintAudit walks tables. Native frames are userdata, so include their Lua fields too.
pub fn writes(sim: &mut Simulator) -> Result<Vec<String>> {
    sim.exec("WowCompanion_TaintAudit.Start()")?;
    for _ in 0..120 {
        if sim.eval_json("return WowCompanion_TaintAudit.result.done", "@check", &Json::Null)? == true {
            break;
        }
        sim.tick(1. / 60.)?;
    }
    let result = sim.eval_json("return WowCompanion_TaintAudit.result", "@check", &Json::Null)?;
    assert_eq!(result["done"], Json::Bool(true));
    let mut hits: Vec<String> = result["hits"]
        .as_array()
        .map(|a| a.iter().map(|h| h.as_str().unwrap().to_string()).collect())
        .unwrap_or_default();
    assert_eq!(result["count"], Json::from(hits.len() as u64));
    let fields = sim.eval_json("return SIM_FRAME_WRITES()", "@frames", &Json::Null)?;
    hits.extend(fields.as_array().into_iter().flatten().map(|h| h.as_str().unwrap().to_owned()));
    Ok(hits)
}

pub fn clean(sim: &mut Simulator) -> Result<Vec<String>> {
    let hits = writes(sim)?;
    for hit in &hits {
        assert!(
            include_str!("../taint_known.txt").lines().any(|line| line == hit),
            "new addon write: {hit}"
        );
    }
    Ok(hits)
}
