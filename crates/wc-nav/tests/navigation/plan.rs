use super::*;

#[derive(Clone, Copy, Debug)]
struct Point(f64, f64);
impl Point {
    fn read(t: &Table) -> mlua::Result<Self> {
        Ok(Self(t.get("x")?, t.get("y")?))
    }
    fn distance(self, b: Self) -> f64 {
        (self.0 - b.0).hypot(self.1 - b.1)
    }
}

// A state remembers how it arrived. Two tickets cannot be chained and a
// walk may only follow a flight, a ground link, or the initial state.
fn fastest(points: &[Point], links: &[(usize, usize, usize, f64)]) -> f64 {
    let mut edges = vec![vec![]; points.len()];
    for &(a, b, kind, cost) in links {
        edges[a].push((b, kind, cost))
    }
    for (i, &a) in points.iter().enumerate() {
        for (j, &b) in points.iter().enumerate() {
            if i != j {
                let detour = 1. + (a.0 * 12.9898 + a.1 * 78.233 + b.0 * 3.17 + b.1 * 0.71).sin().abs();
                edges[i].push((j, 0, a.distance(b) / 7. * detour))
            }
        }
    }
    let mut best = vec![f64::INFINITY; 3 * points.len()];
    let mut done = vec![false; best.len()];
    best[2] = 0.;
    loop {
        let (state, &time) = best
            .iter()
            .enumerate()
            .filter(|(i, _)| !done[*i])
            .min_by(|a, b| a.1.total_cmp(b.1))
            .unwrap();
        let i = state / 3;
        if i == 1 {
            return time;
        }
        done[state] = true;
        for &(j, kind, cost) in &edges[i] {
            if kind == 2 || kind != state % 3 {
                let to = 3 * j + kind;
                best[to] = best[to].min(time + cost);
            }
        }
    }
}

#[test]
fn dijkstra() -> Result<()> {
    let lua = game(&[
        "WowCompanion_Travel/TravelData",
        "WowCompanion_Travel/Travel",
        "WowCompanion_Travel/Plan",
    ])?;
    lua.load(include_str!("plan.lua")).set_name("@plan.lua").exec()?;
    let g = lua.globals();
    let travel = g.get::<Table>("WC")?.get::<Table>("Travel")?;
    let data = travel.get::<Table>("Data")?;
    let nodes = data.get::<Table>("nodes")?;
    let mut rng = Rng::with_seed(5);
    let (mut walked, mut offered) = (0, 0);
    for case in 0..200 {
        let continent = rng.i32(0..=1);
        let mut on = vec![];
        for pair in nodes.pairs::<i32, Table>() {
            let (id, t) = pair?;
            if t.get::<i32>("c")? == continent {
                on.push((id, Point::read(&t)?))
            }
        }
        let range = |f: fn(Point) -> f64| {
            let values = on.iter().map(|(_, p)| f(*p));
            (
                values.clone().fold(f64::INFINITY, f64::min),
                values.fold(f64::NEG_INFINITY, f64::max),
            )
        };
        let (x0, x1) = range(|p| p.0);
        let (y0, y1) = range(|p| p.1);
        let mut point = || Point(x0 + rng.f64() * (x1 - x0), y0 + rng.f64() * (y1 - y0));
        let (a, b) = (point(), point());
        let a2 = (case % 10 == 0).then(point);
        on.sort_by_key(|p| p.0);
        rng.shuffle(&mut on);
        on.truncate(rng.usize(0..=on.len()));
        on.sort_by_key(|p| p.0);
        let known: Function = lua
            .load("local ids=... return function(n) return ids[n]==true end")
            .call(lua.create_table_from(on.iter().map(|(n, _)| (*n, true)))?)?;
        let mut points = vec![a, b];
        let mut links = vec![];
        for (i, &(id, p)) in on.iter().enumerate() {
            points.push(p);
            let flights = travel.call_function::<Table>("FlightsFrom", (id, &known))?;
            for (j, (to, _)) in on.iter().enumerate() {
                if let Some(f) = flights.get::<Option<Table>>(*to)? {
                    if let Some(t) = f.get::<Option<f64>>("seconds")? {
                        links.push((2 + i, 2 + j, 1, t))
                    }
                }
            }
        }
        for group in ["transfers", "passages"] {
            for pair in data.get::<Table>(group)?.pairs::<mlua::Value, Table>() {
                let (_, link) = pair?;
                if link.get::<Option<String>>("side")?.is_some_and(|s| s != "test") {
                    continue;
                }
                let stops = link.get::<Vec<Table>>("stops")?;
                let mut ground = vec![];
                for stop in &stops {
                    if stop.get::<i32>("c")? == continent {
                        ground.push(Point::read(stop)?)
                    }
                }
                if ground.len() != stops.len() {
                    continue;
                }
                let time = link
                    .get::<Option<f64>>("seconds")?
                    .unwrap_or_else(|| ground[0].distance(ground[1]) / 7.);
                let indexes = points.len()..points.len() + ground.len();
                for i in indexes.clone() {
                    for j in indexes.clone() {
                        if i != j {
                            links.push((i, j, 2, time))
                        }
                    }
                }
                points.extend(ground);
            }
        }
        let place = |p: Point| g.call_function::<Table>("place", (continent, p.0, p.1));
        let (time, count): (f64, usize) =
            g.call_function("check", (place(a)?, place(b)?, known, a2.map(place).transpose()?))?;
        walked += count;
        offered += points.len() * (points.len() - 1);
        let want = fastest(&points, &links);
        assert!(
            (time - want).abs() < 1e-6,
            "case {case} {a:?} -> {b:?}: {time} vs {want}"
        );
    }
    assert!(walked * 2 < offered);
    g.call_function::<()>("controls", ())?;
    Ok(())
}
