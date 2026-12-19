use super::*;

pub fn linked<T>(
    root: &Path,
    writes: usize,
    saves: &V,
    setup: impl FnOnce(&mut Session) -> Result<()>,
    f: impl FnOnce(&mut Session) -> Result<T>,
) -> Result<T> {
    let temp = Temp::create(&env::temp_dir(), "stream")?;
    let mut extra = vec![];
    for n in 1..=3 + writes {
        let id = format!("WowCompanion_S{n:03}");
        let path = temp.0.join(&id);
        fs::create_dir(&path)?;
        fs::write(
            path.join(format!("{id}.toc")),
            "## LoadOnDemand: 1\nMail.lua\n",
        )?;
        fs::write(
            path.join("Mail.lua"),
            format!(
                r#"
            WowCompanion_Mail={{v=WC.Wire.Version,owner=UnitGUID("player"),session=WC.Link.Loads(),set=0,bell={n},
                stream=StreamDescriptor,writes={{{{n={n},messages={{Publication}}}}}}}}
        "#
            ),
        )?;
        extra.push(path);
    }
    with_session(&pack::Pack::load(root, &extra)?, |s| {
        s.sim.exec_host(r#"
            WowCompanion_Build="sim"
            WowCompanionLinkDB={mailOwner=UnitGUID("player")}
            SetCVar("Sound_MasterVolume","1")
            SetCVar("Sound_EnableSoundWhenGameIsInBG","1")
            local prefix="Interface\\AddOns\\WowCompanion_Link\\Signals\\"
            local bell=0
            Pulse='a'
            Published=3
            function PlaySoundFile(path) return true,path end
            function C_Sound.IsPlaying(path)
                if path==prefix.."pulse-"..Pulse..".wav" then return true end
                if bell<Published and path==prefix..("g0-%03d.wav"):format(bell+1) then bell=bell+1 return true end
                return StreamPlaying and StreamPlaying(path,prefix)
            end
        "#,"@link_signals")?;
        s.sim.call_host_chunk_json("for key,value in pairs(...) do _G[key]=value end", "@saved", saves)?;
        s.run(&json!({"op":"boot"}))?;
        setup(s)?;
        s.tick(0.25, 6)?;
        s.sim.exec("Pulse='b'")?;
        s.tick(0.25, 11)?;
        s.sim.exec("assert(WC.Link.Unheard()==nil)")?;
        s.tick(1. / 60., 30)?;
        s.sim.exec("assert(WC.Link.Slots()==3)")?;
        f(s)
    })
}
pub fn connected<T>(
    root: &Path,
    batches: &str,
    f: impl FnOnce(&mut Session) -> Result<T>,
) -> Result<T> {
    linked(
        root,
        0,
        &json!({}),
        |s| {
            s.sim.call_host_chunk_json(
                include_str!("stream.lua"),
                "@stream_fixture",
                &serde_json::from_str(batches)?,
            )?;
            Ok(())
        },
        |s| {
            s.sim.exec("assert(Delivered())")?;
            f(s)
        },
    )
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
