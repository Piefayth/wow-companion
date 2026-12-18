use super::*;

// The link loads its mail via the real LoadOnDemand addon manager.
pub fn connected<T>(root: &Path, batches: &str, f: impl FnOnce(&mut Session) -> Result<T>) -> Result<T> {
    let temp = Temp::create(&env::temp_dir(), "stream")?;
    let mut extra = vec![];
    for n in 1..=3 {
        let id = format!("WowCompanion_S{n:03}");
        let path = temp.0.join(&id);
        fs::create_dir(&path)?;
        fs::write(path.join(format!("{id}.toc")), "## LoadOnDemand: 1\nMail.lua\n")?;
        fs::write(
            path.join("Mail.lua"),
            format!(
                r#"
            WowCompanion_Mail={{v=WC.Wire.Version,owner=UnitGUID("player"),session=WC.Link.Loads(),set=0,bell={n},
                stream={{v=WC.Wire.Version,build="sim",generation=1,capacity=8192,next_slot=1,next_seq=1}}}}
        "#
            ),
        )?;
        extra.push(path);
    }
    with_session(&pack::Pack::load(root, &extra)?, |s| {
        s.sim.exec(
            r#"
            WowCompanionLinkDB={mailOwner=UnitGUID("player")}
            SetCVar("Sound_MasterVolume","1")
            SetCVar("Sound_EnableSoundWhenGameIsInBG","1")
        "#,
        )?;
        s.run(&json!({"op":"boot"}))?;
        // FSB2 batches captured from the companion's sim-stream encoder, in publication order.
        s.sim.call_host_chunk_json(
            include_str!("stream.lua"),
            "@stream_fixture",
            &serde_json::from_str(batches)?,
        )?;
        s.sim.exec("Pulse='a'")?;
        s.tick(0.25, 6)?;
        s.sim.exec("Pulse='b'")?;
        s.tick(0.25, 11)?;
        s.sim.exec("assert(WC.Link.Unheard()==nil)")?;
        s.tick(1. / 60., 30)?;
        s.sim.exec("assert(Delivered())")?;
        f(s)
    })
}
pub fn deliver(s: &mut Session) -> Result<()> {
    s.sim.call_global_noargs("Stage")?;
    for _ in 0..80 {
        s.tick(0.05, 1)?;
        if s.sim.eval_json("return Delivered()", "@link", &V::Null)? == true {
            return Ok(());
        }
    }
    Err("stream did not settle".into())
}
