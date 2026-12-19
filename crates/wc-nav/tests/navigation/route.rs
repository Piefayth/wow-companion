use super::*;

fn pins() -> Result<(Lua, Function)> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let lua = lua_runtime()?;
    lua.load(include_str!("map.lua")).set_name("@map.lua").exec()?;
    install_kept(&lua, &root)?;
    let pins = root.join("addon/WowCompanion_Pins");
    lua.load(pins.join("Pins.lua")).exec()?;
    let route = lua.load(pins.join("Route.lua")).into_function()?;
    route.call::<()>(())?;
    Ok((lua, route))
}

#[test]
fn map_layers() -> Result<()> {
    let (lua, route) = pins()?;
    lua.load(include_str!("route.lua"))
        .set_name("@route.lua")
        .call::<()>(route)?;
    Ok(())
}

#[test]
fn clipping() -> Result<()> {
    let (lua, _) = pins()?;
    let clip = lua.globals().get::<Table>("WCPins")?.get::<Function>("Clip")?;
    let mut rng = Rng::with_seed(3);
    for _ in 0..400 {
        let [x, y, u, v] = std::array::from_fn(|_| rng.f64() * 300. - 150.);
        let (dx, dy) = (u - x, v - y);
        let inside: Vec<_> = (0..=200)
            .map(|t| (x + dx * t as f64 / 200., y + dy * t as f64 / 200.))
            .filter(|(a, b)| a.hypot(*b) < 70. - 1e-6)
            .collect();
        let result = clip.call::<Clipped>((x, y, u, v, 70))?;
        let Some(a) = result.0 else {
            assert!(inside.len() <= 1);
            continue;
        };
        for (a, b) in [(a, result.1.unwrap()), (result.2.unwrap(), result.3.unwrap())] {
            assert!((dx * (b - y) - dy * (a - x)).abs() <= 1e-6 * dx.hypot(dy).max(1.));
            assert!(a.hypot(b) <= 70. + 1e-6);
            assert!(inside.is_empty() || inside.iter().any(|(i, j)| (a - i).hypot(b - j) <= 2.));
        }
    }
    Ok(())
}

type Clipped = (Option<f64>, Option<f64>, Option<f64>, Option<f64>);
