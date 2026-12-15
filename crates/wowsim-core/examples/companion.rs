//! Run with the offline UI cache directory and an output directory as arguments.
use std::{fs, io::BufWriter, path::Path, time::Instant};
use wowsim_core::{
    assets::Assets,
    render::Renderer,
    text::Fonts,
    tree::{Kind, Tree},
    vm::Simulator,
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

fn assets(root: &Path, cache: &Path) -> Result<(Fonts, Assets)> {
    let font = |name: &str| -> Result<_> {
        Ok(fontdue::Font::from_bytes(
            fs::read(cache.join("fonts").join(name))?,
            Default::default(),
        )?)
    };
    let mut fonts = Fonts::new(font("FRIZQT__.TTF")?);
    for name in ["ARIALN.TTF", "MORPHEUS.TTF", "skurri.ttf"] {
        fonts.add(&format!("Fonts\\{name}"), font(name)?)
    }
    let mut art = Assets::default();
    for item in fs::read_dir(cache.join("atlases"))? {
        let path = item?.path();
        if path.extension().is_some_and(|e| e == "png") {
            art.decode(
                path.file_stem().unwrap().to_str().unwrap(),
                &fs::read(&path)?,
            )?;
        }
    }
    let interface = cache.join("Interface");
    for folder in fs::read_dir(&interface)? {
        for item in fs::read_dir(folder?.path())? {
            let path = item?.path();
            let name = path
                .strip_prefix(cache)?
                .with_extension("")
                .to_string_lossy()
                .replace('/', "\\");
            art.decode(&name, &fs::read(path)?)?;
        }
    }
    for addon in [
        "WowCompanion",
        "WowCompanion_Agent",
        "WowCompanion_Pins",
        "WowCompanion_Nav",
    ] {
        let path = root.join(addon).join("Art");
        if !path.is_dir() {
            continue;
        }
        for item in fs::read_dir(path)? {
            let path = item?.path();
            if path.extension().is_some_and(|e| e == "tga") {
                let name = path.file_stem().unwrap().to_string_lossy();
                art.decode(
                    &format!(r"Interface\AddOns\{addon}\Art\{name}"),
                    &fs::read(&path)?,
                )?;
            }
        }
    }
    Ok((fonts, art))
}
fn main() -> Result<()> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
    let args: Vec<_> = std::env::args_os().collect();
    if args.len() != 3 {
        return Err("expected CACHE_DIR OUTPUT_DIR".into());
    }
    let out = Path::new(&args[2]);
    fs::create_dir_all(out)?;
    let start = Instant::now();
    let (fonts, art) = assets(&root, Path::new(&args[1]))?;
    println!("assets {:.3} ms", start.elapsed().as_secs_f64() * 1000.);
    let start = Instant::now();
    let mut tree = Tree::new(1280, 800, fonts);
    for row in fs::read_to_string(Path::new(&args[1]).join("maps.tsv"))?.lines() {
        let cols: Vec<_> = row.split('\t').collect();
        let bounds = match &cols[4..] {
            [] => None,
            [inst, l, r, b, t] => Some((
                inst.parse()?,
                [l.parse()?, r.parse()?, b.parse()?, t.parse()?],
            )),
            _ => return Err("bad map bounds".into()),
        };
        tree.world.maps.insert(
            cols[0].parse()?,
            wowsim_core::tree::Map {
                name: cols[1].into(),
                kind: cols[2].parse()?,
                parent: cols[3].parse()?,
                bounds,
            },
        );
    }
    let sim = Simulator::new(tree, art)?;
    let names = sim.boot(&root)?;
    println!(
        "boot {:.3} ms {names:?}",
        start.elapsed().as_secs_f64() * 1000.
    );
    sim.lua
        .load(
            r#"
 local w=assert(WC.Companion.window())
 for n,p in pairs(w.pages) do assert(not p.failed,tostring(n).." "..tostring(p.failed)) end
 WowCompanionAgentDB.windowSize=2
 w:SetSize(760,520)
 w:ClearAllPoints()
 w:SetPoint("CENTER",UIParent)
 ShowUIPanel(w)
 "#,
        )
        .exec()?;
    let art = sim.lua.app_data_ref::<Assets>().unwrap();
    let mut renderer = Renderer::new(&art, 1280, 800);
    for (page, script) in [
        (
            "compendium-home",
            r#"WC.Companion.ShowTab("Compendium"); WC.Companion.Open("compendium",HarvestChecklist.BookPlaces.home())"#,
        ),
        ("chat", r#"WC.Companion.ShowTab("Chat")"#),
    ] {
        sim.lua.load(script).exec()?;
        for _ in 0..30 {
            sim.tick(0.016)?
        }
        let start = Instant::now();
        for _ in 0..100 {
            sim.tick(0.016)?
        }
        let tick = start.elapsed().as_secs_f64() * 10.;
        sim.lua
            .load(
                r#"
 local w=WowCompanionLog
 local x,y,width,height=w:GetRect()
 assert(WC.IsFocused(w)); assert(w:IsVisible() and x==260 and y==140 and width==760 and height==520)
 for _,p in ipairs(WC.Problems()) do error(p.text) end
 "#,
            )
            .exec()?;
        if page == "compendium-home" {
            sim.lua.load("assert(HarvestChecklist.Ready() and HarvestChecklist.BookStore.mapsReady() and not HarvestChecklist.BookUI.wait:Active())").exec()?;
        }
        let t = sim.lua.app_data_ref::<Tree>().unwrap();
        let count = t
            .widgets()
            .filter(|(_, w)| {
                w.kind == Kind::FontString && w.solved().visible && !w.spec().text.value.is_empty()
            })
            .count();
        renderer.render(&t);
        let start = Instant::now();
        for _ in 0..100 {
            std::hint::black_box(renderer.render(&t));
        }
        let render = start.elapsed().as_secs_f64() * 10.;
        println!(
            "{page}: {} nodes, {count} visible labels, tick+solve {tick:.4} ms, render {render:.4} ms, missing {:?}",
            t.widgets().count(),
            renderer.missing
        );
        assert!(renderer.missing.is_empty());
        assert!(
            count > 0
                && renderer
                    .rgba()
                    .chunks_exact(4)
                    .any(|p| p != [14, 15, 18, 255])
        );
        renderer.png(BufWriter::new(fs::File::create(
            out.join(format!("{page}.png")),
        )?))?;
    }
    Ok(())
}
